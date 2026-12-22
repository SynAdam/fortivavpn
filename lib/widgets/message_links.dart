import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;

import '../core/design_system.dart';
import '../core/form_factor.dart';
import 'message_dialog.dart';
import 'tappable.dart';

/// A web address in the text of a message.
@immutable
class MessageLink {
  const MessageLink({
    required this.start,
    required this.end,
    required this.url,
    required this.opens,
  });

  /// Where the address starts and ends in the message's text, in UTF-16
  /// code units, without the punctuation after it.
  final int start;
  final int end;

  /// The address as a link: as written, or with https:// in front of an
  /// address written without one, such as fortivavpn.com/privacy.
  final Uri url;

  /// Whether a tap on the address opens [url], in a message whose links
  /// open ([LinkedMessageText.onOpen]). See [MessageLinks.find].
  final bool opens;

  @override
  bool operator ==(Object other) =>
      other is MessageLink &&
      other.start == start &&
      other.end == end &&
      other.url == url &&
      other.opens == opens;

  @override
  int get hashCode => Object.hash(start, end, url, opens);

  @override
  String toString() => 'MessageLink($start, $end, $url, opens: $opens)';
}

/// One run of a message as it is laid out: plain text, or an address.
@immutable
class MessagePart {
  const MessagePart(this.shown, {this.link, this.written});

  /// What is laid out. For an address, the address with the marks that
  /// keep it together ([MessageLinks.keepTogether]).
  final String shown;

  /// The address in this run, or null for plain text.
  final MessageLink? link;

  /// The address as written in the message, without the marks. Null for
  /// plain text.
  final String? written;
}

/// Web addresses in support chat messages, and how they are laid out.
abstract final class MessageLinks {
  /// The characters an address may hold: printable ASCII, but not quotes
  /// or angle brackets. An address ends at the first letter that is not
  /// ASCII, so a Persian or Chinese word written right after it, with no
  /// space, stays out of it, and so does Persian and Arabic punctuation.
  static const _chars = r'''[^\s<>"'`\u0080-\uffff]''';

  /// A letter, a mark on a letter or a digit, in any script.
  static final _letter = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

  /// A character that is drawn as nothing: a format character, such as a
  /// zero width space, a soft hyphen or a mark that sets the direction of
  /// text, or any other default ignorable code point, such as U+2065 or
  /// U+FFF0, which are not assigned yet.
  static final _invisible = RegExp(
    r'[\p{Cf}\p{Default_Ignorable_Code_Point}]',
    unicode: true,
  );

  /// One character an address may hold ([_chars]).
  static final _char = RegExp(_chars);

  static final _address = RegExp(
    // With a scheme, on any host.
    '(?<![A-Za-z0-9])https?://$_chars+'
    '|'
    // Without one, only on fortivavpn.com. Not inside an email address
    // (admin@fortivavpn.com), and not when the name goes on
    // (fortivavpn.com.example).
    r'(?<![\w@.\-/:])(?:[A-Za-z0-9\-]+\.)*fortivavpn\.com(?![\w\-]|\.[A-Za-z0-9])'
    '(?:[/?#]$_chars*)?',
    caseSensitive: false,
  );

  /// Punctuation that ends a sentence, not an address, when it comes last.
  static const _trailing = '.,;:!?*';

  /// The web addresses in [text], in order. An address keeps a closing
  /// bracket only when it also holds the opening one, as in
  /// https://en.wikipedia.org/wiki/Fortiva_(app).
  ///
  /// Only http and https addresses are found, on any site, so no other kind
  /// of link (javascript:, intent:, file:, tel:, data: or an app's own
  /// scheme) is ever a link here. A tap opens an address as it is written,
  /// http or https, and one written without a scheme over https
  /// ([MessageLink.opens]).
  ///
  /// A tap opens nothing when the host written in the address is not the
  /// host it goes to, because the person would read one site and get
  /// another. https://fortivavpn.com@example.org/ goes to example.org,
  /// because the part before the @ is a user name. A host written with %
  /// escapes, such as %66ortivavpn.com or %D0%B0pple.com, does not read as
  /// the host a browser opens either. Nor does a host that goes on in a
  /// letter that is not ASCII, as in münchen.de: the address ends at
  /// https://m, so the person reads a longer host than a tap would open.
  /// The same holds for a host that goes on after a character that is
  /// drawn as nothing, such as a zero width space, a soft hyphen or U+2065.
  /// Such an address is still laid out and copied like any other.
  static List<MessageLink> find(String text) {
    final out = <MessageLink>[];
    for (final m in _address.allMatches(text)) {
      final start = m.start;
      var end = m.end;
      while (end > start) {
        final last = text[end - 1];
        if (_trailing.contains(last) ||
            _unopened(text, start, end, last, ')', '(') ||
            _unopened(text, start, end, last, ']', '[') ||
            _unopened(text, start, end, last, '}', '{')) {
          end--;
        } else {
          break;
        }
      }
      final written = text.substring(start, end);
      final schemed = RegExp(r'^https?://', caseSensitive: false);
      final url = Uri.tryParse(
        schemed.hasMatch(written) ? written : 'https://$written',
      );
      if (url == null || url.host.isEmpty) continue;
      out.add(
        MessageLink(
          start: start,
          end: end,
          url: url,
          opens:
              (url.scheme == 'https' || url.scheme == 'http') &&
              _hostAsWritten(written, url) &&
              !_cutInHost(text, m.end, written),
        ),
      );
    }
    return out;
  }

  /// Whether the host a person reads in [written] is the host of [url]: the
  /// text between :// and the first /, ?, # or backslash (where [Uri] and a
  /// browser end the host), without a port, in any case. It is not when a
  /// user name and an @ come before the host, or when the host holds %
  /// escapes. [Uri] decodes some escapes and keeps others, but a browser
  /// decodes them all, so no host with a % is the host it reads as.
  static bool _hostAsWritten(String written, Uri url) {
    final scheme = written.indexOf('://');
    final from = scheme < 0 ? 0 : scheme + 3;
    final to = written.indexOf(RegExp(r'[/?#\\]'), from);
    var host = written
        .substring(from, to < 0 ? written.length : to)
        .toLowerCase();
    if (host.startsWith('[')) {
      // An IPv6 address, [2001:db8::1] or [2001:db8::1]:8080.
      final close = host.indexOf(']');
      if (close < 0) return false;
      host = host.substring(1, close);
    } else {
      final port = host.lastIndexOf(':');
      if (port >= 0) host = host.substring(0, port);
    }
    if (host.contains('%')) return false;
    return host == url.host.toLowerCase();
  }

  /// Whether the address [written] ends in its host while the person reads
  /// it going on, in [text] from [next]. The person then reads a longer
  /// host than the one a tap opens. That is so when a letter that is not
  /// ASCII comes next: https://paypal.coм/ with a Cyrillic м would open
  /// paypal.co. It is also so when characters that are drawn as nothing
  /// ([_invisible]) come next and more of an address comes after them, as
  /// in https://fortivavpn.co with a zero width space or U+2065 before
  /// m/premium. A mark that sets the direction, followed by a space or by
  /// punctuation that ends a sentence, hides nothing. An address that ends
  /// in its path opens the part before the cut, which is underlined.
  static bool _cutInHost(String text, int next, String written) {
    final scheme = written.indexOf('://');
    final from = scheme < 0 ? 0 : scheme + 3;
    if (written.indexOf(RegExp(r'[/?#\\]'), from) >= 0) return false;
    // What the person reads after the address: the text from [next] without
    // its invisible characters, as far as an address could go on.
    var i = next;
    var hidden = false;
    final more = StringBuffer();
    while (i < text.length) {
      final invisible = _invisible.matchAsPrefix(text, i);
      if (invisible != null) {
        hidden = true;
        i = invisible.end;
      } else if (hidden && _char.matchAsPrefix(text, i) != null) {
        more.write(text[i]);
        i++;
      } else {
        break;
      }
    }
    if (_letter.matchAsPrefix(text, i) != null) return true;
    var rest = more.toString();
    while (rest.isNotEmpty && '$_trailing)]}'.contains(rest[rest.length - 1])) {
      rest = rest.substring(0, rest.length - 1);
    }
    return rest.isNotEmpty;
  }

  /// Whether [last] is the closing bracket [close] with fewer [open] than
  /// [close] in text[start..end).
  static bool _unopened(
    String text,
    int start,
    int end,
    String last,
    String close,
    String open,
  ) {
    if (last != close) return false;
    final address = text.substring(start, end);
    return open.allMatches(address).length < close.allMatches(address).length;
  }

  /// Left-to-right isolate and pop directional isolate: the address reads
  /// left to right as one run inside right-to-left text, and punctuation at
  /// its ends stays with it.
  static const _isolate = '\u2066';
  static const _popIsolate = '\u2069';

  /// Word joiner: no line break here.
  static const _join = '\u2060';

  /// Zero width space: a line may break here.
  static const _breakHere = '\u200B';

  static final _marks = RegExp('[$_isolate$_popIsolate$_join$_breakHere]');

  /// Where a line may break inside an address too long for one line: after
  /// one of these, once past the host.
  static const _pathBreaks = '/?&#=-_.';

  /// [address] with marks that keep it together when it is laid out.
  ///
  /// A line never breaks inside it, so an address that fits on a line is
  /// drawn whole on one line, never cut after https://. With [breakable],
  /// for an address longer than a line, a line may break after a slash or
  /// another separator in its path, but not inside its scheme or host. Only
  /// with [breakHost] too, for a host that does not fit on a line by
  /// itself, may a line break after :// or after a dot of the host. The
  /// marks are invisible and take no room; [withoutMarks] takes them out
  /// again.
  static String keepTogether(
    String address, {
    bool breakable = false,
    bool breakHost = false,
  }) {
    final scheme = address.indexOf('://');
    final host = scheme < 0 ? 0 : scheme + 3;
    final path = _pathStart(address);
    final out = StringBuffer(_isolate);
    for (var i = 0; i < address.length; i++) {
      out.write(address[i]);
      if (i == address.length - 1) break;
      final c = address[i];
      final canBreak =
          (breakable && i >= path && _pathBreaks.contains(c)) ||
          (breakHost && (i == host - 1 || (i >= host && i < path && c == '.')));
      out.write(canBreak ? _breakHere : _join);
    }
    out.write(_popIsolate);
    return out.toString();
  }

  /// Where the path of [address] starts: the first /, ? or # after its
  /// host, or its length when it has none.
  static int _pathStart(String address) {
    final scheme = address.indexOf('://');
    final from = scheme < 0 ? 0 : scheme + 3;
    final at = address.indexOf(RegExp('[/?#]'), from);
    return at < 0 ? address.length : at;
  }

  /// The scheme and host of [address], with the slash after them.
  static String _head(String address) =>
      address.substring(0, math.min(_pathStart(address) + 1, address.length));

  /// [text] without the marks [keepTogether] puts in, as it is copied.
  static String withoutMarks(String text) => text.replaceAll(_marks, '');

  /// [text] cut into plain runs and the addresses in [links], each address
  /// laid out in the form [forms] gives it.
  static List<MessagePart> _partsOf(
    String text,
    List<MessageLink> links,
    List<_Form> forms,
  ) {
    final out = <MessagePart>[];
    var at = 0;
    for (var i = 0; i < links.length; i++) {
      final link = links[i];
      if (link.start > at) out.add(MessagePart(text.substring(at, link.start)));
      final written = text.substring(link.start, link.end);
      final shown = keepTogether(
        written,
        breakable: forms[i] != _Form.whole,
        breakHost: forms[i] == _Form.breakHost,
      );
      out.add(MessagePart(shown, link: link, written: written));
      at = link.end;
    }
    if (at < text.length) out.add(MessagePart(text.substring(at)));
    return out;
  }

  /// [text] cut into parts for a box [maxWidth] wide, in [style] and
  /// [direction] as [context] draws it: at its text scale, and in bold when
  /// bold text is asked for. The typed reply (TypedText) and the finished
  /// one ([LinkedMessageText]) lay out the same parts, so no line breaks
  /// differently when the typing ends.
  ///
  /// Each address is kept whole, unless the text laid out at this width
  /// cuts it: then it may break inside its path. If its scheme and host are
  /// still cut, it may break after :// or a dot of the host too. The text
  /// is laid out to see this, not the address alone, because a line cannot
  /// break between an address and what is written right against it, such
  /// as a bracket or a quote before it or a full stop after it, so that run
  /// can be wider than the address.
  static List<MessagePart> layOut(
    BuildContext context,
    String text,
    List<MessageLink> links,
    TextStyle style,
    double maxWidth,
    TextDirection direction,
  ) {
    final forms = List.filled(links.length, _Form.whole);
    if (links.isEmpty || !maxWidth.isFinite) {
      return _partsOf(text, links, forms);
    }
    var drawn = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      drawn = drawn.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final painter = TextPainter(
      textDirection: direction,
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    try {
      for (var i = 0; i < links.length; i++) {
        while (forms[i] != _Form.breakHost &&
            _cut(painter, text, links, forms, i, drawn, maxWidth)) {
          forms[i] = _Form.values[forms[i].index + 1];
        }
      }
    } finally {
      painter.dispose();
    }
    return _partsOf(text, links, forms);
  }

  /// Whether [text], laid out in [painter] with the addresses in [forms],
  /// has a line break where the [i]th address may not break: anywhere in it
  /// when it is kept whole, and inside its scheme and host when it may
  /// break inside its path. With no place to break there, a line too
  /// narrow for the run is cut at whatever letter fills it.
  static bool _cut(
    TextPainter painter,
    String text,
    List<MessageLink> links,
    List<_Form> forms,
    int i,
    TextStyle style,
    double maxWidth,
  ) {
    final parts = _partsOf(text, links, forms);
    var from = 0;
    var seen = 0;
    for (final part in parts) {
      if (part.link != null && seen++ == i) break;
      from += part.shown.length;
    }
    // The same spans as the finished message draws.
    painter.text = TextSpan(
      style: style,
      children: [for (final part in parts) TextSpan(text: part.shown)],
    );
    painter.layout(maxWidth: maxWidth);
    final written = text.substring(links[i].start, links[i].end);
    final letters = forms[i] == _Form.whole
        ? written.length
        : _head(written).length;
    // In the address as shown, its first letter follows the isolate, and
    // a mark follows each letter.
    return !_onOneLine(painter, from + 1, from + 1 + 2 * (letters - 1));
  }

  /// Whether the letters at offsets [a] and [b] are laid out on one line.
  static bool _onOneLine(TextPainter painter, int a, int b) {
    List<TextBox> box(int at) => painter.getBoxesForSelection(
      TextSelection(baseOffset: at, extentOffset: at + 1),
    );
    final first = box(a);
    final last = box(b);
    if (first.isEmpty || last.isEmpty) return true;
    return (first.first.top - last.first.top).abs() < 1;
  }
}

/// How an address is laid out ([MessageLinks.keepTogether]): whole, with
/// breaks allowed inside its path, or inside its host too.
enum _Form { whole, breakable, breakHost }

/// A finished message in the support chat: laid out in its own language's
/// direction as [MessageText] lays it out, selectable, with its web
/// addresses kept together. With [onOpen], the ones a tap may open
/// ([MessageLink.opens]) are underlined and open with a tap.
///
/// Each message is selected on its own. A long press (or a right click)
/// offers Copy and Select all, and what is copied is the text as written,
/// without the marks that keep an address together. The selection never
/// takes a tap on a link: a tap opens it, with a finger or a mouse.
///
/// A touch on the message takes the focus only to select: a tap that
/// selects nothing leaves it where it was, so the box a reply is typed in
/// keeps it and the keyboard stays up.
///
/// On a TV each address that opens is also a button under the text, one
/// for each address, in the order they are written. A remote cannot move
/// to an address inside the text, but it can move to a button.
class LinkedMessageText extends StatefulWidget {
  const LinkedMessageText(
    this.text, {
    super.key,
    required this.language,
    this.style,
    this.onOpen,
  });

  final String text;

  /// The language the text is laid out in. See [MessageText].
  final String language;
  final TextStyle? style;

  /// Opens an address that was tapped, or whose button was pressed on a
  /// TV. Null: no address in the message opens, none is underlined, and a
  /// TV shows no button.
  final void Function(Uri url)? onOpen;

  @override
  State<LinkedMessageText> createState() => _LinkedMessageTextState();
}

class _LinkedMessageTextState extends State<LinkedMessageText> {
  /// Off the focus order, so a remote or the Tab key does not stop on
  /// every message on the way to the buttons. A click gives it the focus a
  /// selection needs, and so does a touch once it selects something or
  /// when no text field has the focus ([_pointerDown]).
  final _focus = FocusNode(
    debugLabel: 'message text',
    skipTraversal: true,
    canRequestFocus: false,
  );
  final _copy = _CopyWithoutMarks();

  late List<MessageLink> _links;
  final _taps = <TapGestureRecognizer?>[];

  @override
  void initState() {
    super.initState();
    _findLinks();
  }

  @override
  void didUpdateWidget(LinkedMessageText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.onOpen != widget.onOpen) {
      _findLinks();
    }
  }

  void _findLinks() {
    _disposeTaps();
    _links = MessageLinks.find(widget.text);
    final open = widget.onOpen;
    for (final link in _links) {
      _taps.add(
        open != null && link.opens
            ? (TapGestureRecognizer()..onTap = () => open(link.url))
            : null,
      );
    }
  }

  void _disposeTaps() {
    for (final tap in _taps) {
      tap?.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _disposeTaps();
    _copy.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Decides, before the selection sees a pointer go down, whether the
  /// message may take the focus with it. A touch does not take it from a
  /// text field, so a tap on a message does not close the keyboard: on
  /// Android and iOS a touch outside a text field leaves it the focus. A
  /// click takes it, as a click outside a text field takes the focus from
  /// it everywhere. A touch while no text field has the focus takes it, so
  /// a tap on another message clears the selection in this one.
  void _pointerDown(PointerDownEvent event) {
    _focus.canRequestFocus =
        event.kind != PointerDeviceKind.touch || !_textFieldFocused();
  }

  /// Whether a text field, such as the box a reply is typed in, has the
  /// focus.
  static bool _textFieldFocused() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        context.mounted &&
        context.findAncestorStateOfType<EditableTextState>() != null;
  }

  /// Takes the focus once a touch selects something, such as a word with a
  /// long press, so the selection clears when the focus moves on.
  void _selectionChanged(SelectedContent? content) {
    if (content == null || content.plainText.isEmpty || _focus.hasFocus) {
      return;
    }
    _focus.canRequestFocus = true;
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final style = MessageText.styleFor(widget.language, widget.style);
    final direction = MessageText.isRtl(widget.language)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final message = SelectionArea(
      focusNode: _focus,
      onSelectionChanged: _selectionChanged,
      child: Listener(
        onPointerDown: _pointerDown,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final parts = MessageLinks.layOut(
              context,
              widget.text,
              _links,
              style,
              constraints.maxWidth,
              direction,
            );
            return Directionality(
              textDirection: direction,
              child: SelectionContainer(
                delegate: _copy,
                child: Text.rich(
                  TextSpan(children: [for (final p in parts) _span(p, style)]),
                  style: style,
                ),
              ),
            );
          },
        ),
      ),
    );
    final open = widget.onOpen;
    if (!FormFactor.isTv || open == null) return message;
    // One button for each address, the first time it is written.
    final seen = <Uri>{};
    final buttons = [
      for (final link in _links)
        if (link.opens && seen.add(link.url))
          _LinkButton(
            written: widget.text.substring(link.start, link.end),
            link: link,
            style: style,
            onTap: () => open(link.url),
          ),
    ];
    if (buttons.isEmpty) return message;
    // Outside the selection, so a selection never copies them. In the
    // message's own direction: from the right in Persian.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      textDirection: direction,
      children: [
        message,
        const SizedBox(height: AppDesign.space8),
        Directionality(
          textDirection: direction,
          child: Wrap(
            spacing: AppDesign.space8,
            runSpacing: AppDesign.space8,
            children: buttons,
          ),
        ),
      ],
    );
  }

  InlineSpan _span(MessagePart part, TextStyle style) {
    final link = part.link;
    if (link == null) return TextSpan(text: part.shown);
    final tap = _taps[_links.indexOf(link)];
    return TextSpan(
      text: part.shown,
      // A screen reader gets the address as written.
      semanticsLabel: part.written,
      recognizer: tap,
      mouseCursor: tap == null ? MouseCursor.defer : SystemMouseCursors.click,
      // Underlined in the colour of the text around it: a link, without a
      // colour that means something else in the app. The underline takes
      // no room, so the lines are the ones the typed reply had.
      style: tap == null
          ? null
          : TextStyle(
              decoration: TextDecoration.underline,
              decorationColor: style.color,
            ),
    );
  }
}

/// A button under a message on a TV that opens one of its addresses. It
/// shows the address as the message shows it: whole on one line when it
/// fits, and broken only where the message would break it.
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.written,
    required this.link,
    required this.style,
    required this.onTap,
  });

  /// The address as written in the message.
  final String written;
  final MessageLink link;
  final TextStyle style;
  final VoidCallback onTap;

  static const double _iconSize = 18;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: Tappable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 12, 6),
          decoration: BoxDecoration(
            border: Border.all(color: AppDesign.outline),
            borderRadius: BorderRadius.circular(AppDesign.radiusMedium),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.open_in_new_rounded,
                size: _iconSize,
                color: AppDesign.textTertiary,
              ),
              const SizedBox(width: AppDesign.space8),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // The address alone, laid out as the message lays out
                    // its addresses, for the room the button has.
                    final part = MessageLinks.layOut(
                      context,
                      written,
                      [
                        MessageLink(
                          start: 0,
                          end: written.length,
                          url: link.url,
                          opens: link.opens,
                        ),
                      ],
                      style,
                      constraints.maxWidth,
                      Directionality.of(context),
                    ).single;
                    return Text(
                      part.shown,
                      style: style,
                      // A screen reader gets the address as written.
                      semanticsLabel: written,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What a selection inside a message copies, shares or hands to another
/// app: the text as written, without the invisible marks that keep an
/// address together.
class _CopyWithoutMarks extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    if (content == null) return null;
    return SelectedContent(
      plainText: MessageLinks.withoutMarks(content.plainText),
    );
  }
}
