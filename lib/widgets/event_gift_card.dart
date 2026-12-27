import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../core/design_system.dart';
import '../data/models/gift_event.dart';
import '../l10n/generated/app_localizations.dart';
import '../utils/app_date.dart';
import '../utils/number_localizer.dart';
import 'event_picture.dart';
import 'quota_card.dart';

/// One part of a gift card's words, and the direction it is laid out in.
class GiftLine {
  const GiftLine(this.text, this.direction);

  final String text;
  final TextDirection direction;
}

/// The words of a gift card, each with the direction it is laid out in.
///
/// The team's words come first, when the backend sent them in the app's
/// language (GiftEventText), laid out in that language's direction. A part
/// the team left empty, or an event with no words in the app's language,
/// uses the app's own words, so nobody gets English in place of their
/// language, and a screen never mixes two languages. Words held from
/// before the user changed the app's language are left out until the
/// answer in the new one comes (EventGiftState.languageChanged).
/// `{amount}` and `{date}` are filled from the backend's numbers: the gift
/// for one day in the app's byte format, and the event's end as date and
/// time on the phone's clock. A gift of Premium days has `{days}` in place
/// of `{amount}`: the number with its unit ("7 days").
class GiftWords {
  const GiftWords({
    required this.title,
    required this.body,
    required this.button,
    required this.added,
  });

  final GiftLine title;
  final GiftLine body;
  final GiftLine button;
  final GiftLine added;

  /// The languages whose words run right to left.
  static const rtlLanguages = {'ar', 'fa', 'ur'};

  static GiftWords of(BuildContext context, GiftEvent event) {
    final l10n = S.of(context)!;
    final language = Localizations.localeOf(context).languageCode;
    final text = event.text?.language == language ? event.text : null;
    final app = Directionality.of(context);
    final team = text == null
        ? app
        : (rtlLanguages.contains(text.language)
              ? TextDirection.rtl
              : TextDirection.ltr);
    final premium = event.givesPremium;
    // What the gift is, and its placeholder in the team's words.
    final gift = premium
        ? giftDays(context, event.premiumDays)
        : giftAmount(context, event.bytesPerDay);
    final placeholder = premium ? '{days}' : '{amount}';
    final date = giftEndText(context, event.endsAt);
    // Each value kept whole in a right to left line, as the data line does.
    String isolate(String s, TextDirection d) =>
        d == TextDirection.rtl ? '\u2068$s\u2069' : s;
    final appGift = isolate(gift, app);
    final appEnd = isolate(date, app);
    GiftLine pick(String teamWords, String appWords) => teamWords.isEmpty
        ? GiftLine(appWords, app)
        : GiftLine(
            teamWords
                .replaceAll(placeholder, isolate(gift, team))
                .replaceAll('{date}', isolate(date, team)),
            team,
          );
    return GiftWords(
      title: pick(text?.title ?? '', l10n.eventGiftTitle),
      body: pick(
        text?.body ?? '',
        premium
            ? l10n.eventGiftPremiumBody(appGift, appEnd)
            : l10n.eventGiftBody(appGift, appEnd),
      ),
      button: pick(text?.button ?? '', l10n.eventGiftButton),
      added: pick(
        text?.added ?? '',
        premium
            ? l10n.eventGiftPremiumAdded(appGift)
            : l10n.eventGiftAdded(appGift, appEnd),
      ),
    );
  }
}

/// [bytes] as an allowance is written ("3 GB"), in the language's digits.
String giftAmount(BuildContext context, int bytes) =>
    QuotaCard.giftAmountOf(bytes, context);

/// A gift of [days] Premium days with its unit ("7 days"), in the language's
/// plural and digits.
String giftDays(BuildContext context, int days) =>
    NumberLocalizer.localize(S.of(context)!.eventGiftDays(days), context);

/// [endsAt] as date and time on the phone's clock, in the app's language:
/// the date as the app writes dates (appDate, the Iranian calendar in
/// Persian), then the time on the 24 hour clock.
String giftEndText(BuildContext context, DateTime endsAt) {
  final local = endsAt.toLocal();
  String time;
  try {
    final locale = Localizations.localeOf(context).toLanguageTag();
    time = DateFormat.Hm(locale).format(local);
  } catch (_) {
    time = DateFormat('HH:mm').format(local);
  }
  return '${appDate(context, local)} ${NumberLocalizer.localize(time, context)}';
}

/// Home's gift card: the picture, the title, the body with the end date,
/// one button that takes the gift, and a close button.
///
/// It never takes focus by itself: on a TV the remote starts on the power
/// button, and reaches the card's two buttons from there. The buttons stay
/// enabled while a claim runs, so a remote's focus stays on them, and a
/// press then does nothing.
class EventGiftCard extends StatefulWidget {
  const EventGiftCard({
    super.key,
    required this.event,
    required this.claiming,
    required this.failed,
    required this.onClaim,
    required this.onClose,
    this.onShown,
    this.buttonFocus,
    this.margin = EdgeInsets.zero,
  });

  final GiftEvent event;

  /// The focus of the button that takes the gift, so Home can tell whether
  /// the remote was on it.
  final FocusNode? buttonFocus;

  /// A claim is on its way: the button shows progress.
  final bool claiming;

  /// The last claim failed: the card says to try again.
  final bool failed;
  final VoidCallback onClaim;
  final VoidCallback onClose;

  /// Called once the card has been on screen, for each event it shows.
  final VoidCallback? onShown;
  final EdgeInsetsGeometry margin;

  static const cardKey = Key('event-gift-card');
  static const buttonKey = Key('event-gift-button');
  static const closeKey = Key('event-gift-close');

  @override
  State<EventGiftCard> createState() => _EventGiftCardState();
}

class _EventGiftCardState extends State<EventGiftCard> {
  @override
  void initState() {
    super.initState();
    _reportShown();
  }

  @override
  void didUpdateWidget(EventGiftCard old) {
    super.didUpdateWidget(old);
    if (old.event.id != widget.event.id) _reportShown();
  }

  void _reportShown() {
    final id = widget.event.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.event.id == id) widget.onShown?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final words = GiftWords.of(context, widget.event);
    final text = AppDesign.textTheme;
    final claiming = widget.claiming;
    return FocusTraversalGroup(
      child: Container(
        key: EventGiftCard.cardKey,
        margin: widget.margin,
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppDesign.space16,
          AppDesign.space12,
          AppDesign.space4,
          AppDesign.space16,
        ),
        decoration: BoxDecoration(
          color: AppDesign.surfaceLow,
          borderRadius: AppDesign.borderRadiusLarge,
          border: Border.all(
            color: AppDesign.protected.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: AppDesign.space4),
                  child: EventPicture(picture: widget.event.picture, size: 52),
                ),
                const SizedBox(width: AppDesign.space12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppDesign.space4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            words.title.text,
                            textDirection: words.title.direction,
                            style: text.titleSmall?.copyWith(
                              color: AppDesign.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppDesign.space4),
                        Text(
                          words.body.text,
                          textDirection: words.body.direction,
                          style: text.bodyMedium?.copyWith(
                            color: AppDesign.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: EventGiftCard.closeKey,
                  onPressed: widget.onClose,
                  tooltip: l10n.eventGiftClose,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: AppDesign.textTertiary,
                  ),
                ),
              ],
            ),
            if (widget.failed)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  top: AppDesign.space8,
                  end: AppDesign.space12,
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.eventGiftTryAgain,
                    style: text.bodySmall?.copyWith(color: AppDesign.error),
                  ),
                ),
              ),
            const SizedBox(height: AppDesign.space12),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppDesign.space12),
              child: FilledButton.icon(
                key: EventGiftCard.buttonKey,
                focusNode: widget.buttonFocus,
                onPressed: claiming ? () {} : widget.onClaim,
                style: giftButtonStyle,
                icon: claiming
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppDesign.protectedBright,
                        ),
                      )
                    : const Icon(Icons.card_giftcard_rounded, size: 18),
                label: Text(
                  words.button.text,
                  textDirection: words.button.direction,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The gift's button: a dark green fill with light green words, the app's
/// colour for something that works for the user. Not the brand fill, which
/// is the look of an offer to buy.
final ButtonStyle giftButtonStyle = FilledButton.styleFrom(
  backgroundColor: AppDesign.protectedContainer,
  foregroundColor: AppDesign.protectedBright,
  iconColor: AppDesign.protectedBright,
  minimumSize: const Size(48, 48),
);

/// What the gift's one-line row on Home says.
enum EventGiftLineKind {
  /// The card was closed and the gift not taken. The row's action takes it.
  waiting,

  /// The gift is taken. Shown until the event ends.
  added,

  /// The allowance holds a gift, and no row says so otherwise.
  part,
}

/// The gift's one-line row on Home, under the data line.
class EventGiftLine extends StatelessWidget {
  const EventGiftLine({
    super.key,
    required this.kind,
    this.event,
    this.bytes = 0,
    this.premiumUntil,
    this.claiming = false,
    this.failed = false,
    this.onClaim,
    this.focusNode,
  });

  final EventGiftLineKind kind;

  /// The focus of the row's button, as [EventGiftCard.buttonFocus].
  final FocusNode? focusNode;

  /// The event, for [EventGiftLineKind.waiting] and [EventGiftLineKind.added].
  final GiftEvent? event;

  /// The gift's part of the day's allowance, for [EventGiftLineKind.part].
  final int bytes;

  /// When this device's Premium ends, shown under the words of a gift of
  /// Premium days once it is taken. Null while the app does not know it.
  final DateTime? premiumUntil;
  final bool claiming;
  final bool failed;
  final VoidCallback? onClaim;

  static const lineKey = Key('event-gift-line');
  static const getItKey = Key('event-gift-get-it');

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final event = this.event;
    final style = AppDesign.textTheme.bodySmall;
    TextDirection? direction;
    String words;
    String? premiumEnd;
    Color color;
    switch (kind) {
      case EventGiftLineKind.waiting:
        words = failed ? l10n.eventGiftTryAgain : l10n.eventGiftWaiting;
        color = failed ? AppDesign.error : AppDesign.textSecondary;
      case EventGiftLineKind.added:
        final shown = event == null ? null : GiftWords.of(context, event).added;
        words = shown?.text ?? '';
        direction = shown?.direction;
        color = AppDesign.protected;
        final until = premiumUntil;
        if (event != null && event.givesPremium && until != null) {
          final rtl = Directionality.of(context) == TextDirection.rtl;
          final date = appDate(context, until);
          premiumEnd = l10n.eventGiftPremiumUntil(
            rtl ? '\u2068$date\u2069' : date,
          );
        }
      case EventGiftLineKind.part:
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final amount = giftAmount(context, bytes);
        words = l10n.eventGiftQuotaPart(rtl ? '\u2068$amount\u2069' : amount);
        color = AppDesign.protected;
    }
    final onClaim = this.onClaim;
    return Padding(
      key: lineKey,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppDesign.space20,
        AppDesign.space4,
        AppDesign.space12,
        0,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Icon(Icons.card_giftcard_rounded, size: 16, color: color),
            const SizedBox(width: AppDesign.space8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    words,
                    textDirection: direction,
                    style: style?.copyWith(color: color),
                  ),
                  if (premiumEnd != null)
                    Text(premiumEnd, style: style?.copyWith(color: color)),
                ],
              ),
            ),
            if (kind == EventGiftLineKind.waiting && onClaim != null)
              TextButton(
                key: getItKey,
                focusNode: focusNode,
                onPressed: claiming ? () {} : onClaim,
                style: TextButton.styleFrom(
                  foregroundColor: AppDesign.protectedBright,
                  minimumSize: const Size(48, 48),
                ),
                child: claiming
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppDesign.protectedBright,
                        ),
                      )
                    : Text(l10n.eventGiftGetIt),
              ),
          ],
        ),
      ),
    );
  }
}
