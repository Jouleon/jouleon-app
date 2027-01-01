// The answer of the assistant as formatted text (jouleon/jouleon#458): headings, lists, tables,
// code, emphasis and links of its Markdown, with the numbers highlighted that the guard could not
// trace to a tool result.
//
// The text comes from a language model, so it never loads anything by itself: a picture is shown
// as its description, HTML as text, and a link names its host and opens only on a click.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../crash_report.dart' show openExternalProvider, webAddress;
import '../../rust/api.dart';

/// Number of an ordered list at the start of a line, also inside a quotation: `12. `.
final _listNumber = RegExp(r'^[ \t>]*(\d+)[.)](?=\s|$)');
final _bullet = RegExp(r'^[ \t>]*[-*+]\s');
final _blank = RegExp(r'^[ \t>]*$');
final _fence = RegExp(r'^[ \t>]*(```|~~~)');
final _heading = RegExp(r'^[ \t>]*#{1,6}\s');

/// Where in [text] the numbers of ordered lists stand. As in Markdown, a line that goes on with
/// a paragraph starts a list only with the number 1: in "a loss of\n18. That is" the 18 belongs
/// to the sentence.
Set<int> _listNumbers(String text) {
  final found = <int>{};
  var paragraph = false;
  var list = false;
  var code = false;
  var pos = 0;
  for (final line in text.split('\n')) {
    final m = _listNumber.firstMatch(line);
    if (_fence.hasMatch(line)) {
      code = !code;
      paragraph = false;
    } else if (code) {
      // Shown as it is.
    } else if (_blank.hasMatch(line)) {
      paragraph = false;
    } else if (m != null && (list || !paragraph || int.parse(m[1]!) == 1)) {
      found.add(pos + m.end - 1 - m[1]!.length);
      (paragraph, list) = (true, true);
    } else if (_bullet.hasMatch(line)) {
      (paragraph, list) = (true, true);
    } else if (_heading.hasMatch(line)) {
      (paragraph, list) = (false, false);
    } else {
      // Text right below an item, or indented, belongs to the item.
      list = list && (paragraph || line.startsWith(RegExp(r'[ \t]')));
      paragraph = true;
    }
    pos += line.length + 1;
  }
  return found;
}

/// [ranges] without the numbers of ordered lists in [text] ("12. Winding"): they count the
/// items and state nothing.
List<UnverifiedNumberDto> withoutListNumbers(
  String text,
  List<UnverifiedNumberDto> ranges,
) {
  if (ranges.isEmpty) return ranges;
  final starts = _listNumbers(text);
  return [
    for (final r in ranges)
      if (!starts.contains(r.start)) r,
  ];
}

// The parser gives no positions in the source, so the numbers are marked in the text before it is
// parsed, with characters for private use: [_openMark] + index of the number, and [_closeMark].
const _closeMark = 0xE000;
const _openMark = 0xE001;
const _lastMark = 0xF8FF;
final _marks = RegExp('[\uE000-\uF8FF]');

/// Web addresses: a mark inside would change where a link leads.
final _addresses = RegExp(r'https?://[^\s<>|]*', caseSensitive: false);

/// [_marks] in a percent-encoded address (UTF-8), for one that [_addresses] does not find.
final _encodedMarks = RegExp(
  '%EE%[89AB][0-9A-F]%[89AB][0-9A-F]|'
  '%EF%(?:[89][0-9A-F]|A[0-3])%[89AB][0-9A-F]',
  caseSensitive: false,
);

/// [text] with marks around [ranges] (UTF-16 indices, as from Rust), except in addresses.
String _marked(String text, List<UnverifiedNumberDto> ranges) {
  final clean = text.replaceAll(_marks, '\uFFFD');
  final addresses = ranges.isEmpty
      ? const <Match>[]
      : _addresses.allMatches(clean).toList();
  final b = StringBuffer();
  var pos = 0;
  for (final (i, r) in ranges.indexed) {
    if (_openMark + i > _lastMark) break;
    final start = r.start.clamp(pos, clean.length);
    final end = r.end.clamp(start, clean.length);
    if (start >= end) continue;
    if (addresses.any((a) => start < a.end && end > a.start)) continue;
    b
      ..write(clean.substring(pos, start))
      ..writeCharCode(_openMark + i)
      ..write(clean.substring(start, end))
      ..writeCharCode(_closeMark);
    pos = end;
  }
  b.write(clean.substring(pos));
  return b.toString();
}

/// `<br>`, which models write inside table cells.
class _BreakTag extends md.InlineSyntax {
  _BreakTag() : super(r'<br\s*/?>', caseSensitive: false);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('br'));
    return true;
  }
}

/// An asterisk between two characters of a formula (`I*I*R`, `2*pi*f`, `(a+b)*c*(d)`, `x**2`) is
/// the sign for "times" or a power. Markdown would take pairs of them as emphasis and drop them.
class _Times extends md.InlineSyntax {
  _Times()
    : super(
        '(?<=[$_word])\\*+(?=[$_word])|(?<=[$_word)\\]])\\*(?=[$_word(\\[])',
        startCharacter: 0x2A,
      );

  /// Letters (Latin, Greek), digits also raised and lowered, and the marks of numbers.
  static const _word =
      '0-9A-Za-z\u00B2\u00B3\u00B5\u00B9\u00C0-\u024F\u0370-\u03FF\u2070-\u209F'
      '\uE000-\uF8FF';

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text(match[0]!));
    return true;
  }
}

List<md.Node> _parse(String text) => md.Document(
  encodeHtml: false,
  blockSyntaxes: const [md.TableSyntax()],
  inlineSyntaxes: [_BreakTag(), _Times()],
).parse(text);

/// Tags that stand in a line of text; every other element is a block of its own.
const _inlineTags = {'a', 'br', 'code', 'em', 'img', 'strong'};

/// Lists and quotations inside each other are drawn up to this depth, deeper ones as text.
const _maxDepth = 12;

/// The Markdown [text] with the [unverified] numbers highlighted and explained in a tooltip.
class AnswerMarkdown extends ConsumerStatefulWidget {
  const AnswerMarkdown({
    super.key,
    required this.text,
    this.unverified = const [],
    this.index = 0,
    this.onPage,
  });

  final String text;

  /// Numbers without a source; UTF-16 indices in [text].
  final List<UnverifiedNumberDto> unverified;

  /// Index of the answer in the conversation, for the keys of the numbers.
  final int index;

  /// Opens the target of a link that is no web address, e.g. another article of the
  /// encyclopedia (`buck.md`). `null`: such a link is shown as plain text.
  final void Function(String target)? onPage;

  @override
  ConsumerState<AnswerMarkdown> createState() => _AnswerMarkdownState();
}

class _AnswerMarkdownState extends ConsumerState<AnswerMarkdown> {
  late List<md.Node> _nodes = _read();
  final _links = <TapGestureRecognizer>[];

  List<md.Node> _read() {
    final ranges = [...widget.unverified]
      ..sort((a, b) => a.start.compareTo(b.start));
    return _parse(_marked(widget.text, ranges));
  }

  @override
  void didUpdateWidget(AnswerMarkdown old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.unverified != widget.unverified) {
      _nodes = _read();
    }
  }

  @override
  void dispose() {
    _dropLinks();
    super.dispose();
  }

  void _dropLinks() {
    for (final l in _links) {
      l.dispose();
    }
    _links.clear();
  }

  @override
  Widget build(BuildContext context) {
    _dropLinks();
    return _blocks(_nodes, DefaultTextStyle.of(context).style, 0);
  }

  /// [nodes] below each other; text between blocks becomes a paragraph.
  Widget _blocks(List<md.Node> nodes, TextStyle style, int depth) {
    final children = <Widget>[];
    final line = <md.Node>[];
    void endLine() {
      if (line.isEmpty) return;
      children.add(_text(line, style));
      line.clear();
    }

    for (final n in nodes) {
      if (n is md.Element && !_inlineTags.contains(n.tag)) {
        endLine();
        children.add(_block(n, style, depth));
      } else {
        line.add(n);
      }
    }
    endLine();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: children,
    );
  }

  Widget _block(md.Element e, TextStyle style, int depth) {
    final theme = Theme.of(context);
    final children = e.children ?? const <md.Node>[];
    if (depth > _maxDepth) return _text([md.Text(e.textContent)], style);
    switch (e.tag) {
      case 'h1' || 'h2':
        return _heading(children, theme.textTheme.titleMedium, style);
      case 'h3' || 'h4' || 'h5' || 'h6':
        return _heading(children, theme.textTheme.titleSmall, style);
      case 'ul' || 'ol':
        return _list(e, style, depth);
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: theme.colorScheme.outline, width: 3),
            ),
          ),
          child: _blocks(children, style, depth + 1),
        );
      case 'pre':
        return Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: _Sideways(
            child: _text([md.Text(e.textContent.trimRight())], _code(style)),
          ),
        );
      case 'table':
        return _table(e, style);
      case 'hr':
        return const Divider();
      default:
        return _blocks(children, style, depth + 1);
    }
  }

  Widget _heading(List<md.Node> nodes, TextStyle? heading, TextStyle style) =>
      Semantics(header: true, child: _text(nodes, style.merge(heading)));

  Widget _list(md.Element e, TextStyle style, int depth) {
    final ordered = e.tag == 'ol';
    final first = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    final items = [
      for (final c in e.children ?? const <md.Node>[])
        if (c is md.Element) c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final (k, item) in items.indexed)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 18),
                child: Text(
                  ordered ? '${first + k}.' : '•',
                  style: style,
                  textAlign: TextAlign.right,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _blocks(item.children ?? const [], style, depth + 1),
              ),
            ],
          ),
      ],
    );
  }

  Widget _table(md.Element e, TextStyle style) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <TableRow>[];
    for (final part in e.children ?? const <md.Node>[]) {
      if (part is! md.Element) continue;
      final head = part.tag == 'thead';
      for (final row in part.children ?? const <md.Node>[]) {
        if (row is! md.Element) continue;
        rows.add(
          TableRow(
            decoration: head
                ? BoxDecoration(color: scheme.surfaceContainerHighest)
                : null,
            children: [
              for (final cell in row.children ?? const <md.Node>[])
                if (cell is md.Element)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: _text(
                      cell.children ?? const [],
                      head
                          ? style.copyWith(fontWeight: FontWeight.bold)
                          : style,
                      align: switch (cell.attributes['align']) {
                        'right' => TextAlign.right,
                        'center' => TextAlign.center,
                        _ => TextAlign.left,
                      },
                    ),
                  ),
            ],
          ),
        );
      }
    }
    return _Sideways(
      child: Table(
        // As wide as the text, long cells wrap.
        defaultColumnWidth: const MinColumnWidth(
          IntrinsicColumnWidth(),
          FixedColumnWidth(260),
        ),
        border: TableBorder.all(color: scheme.outlineVariant),
        children: rows,
      ),
    );
  }

  TextStyle _code(TextStyle style) =>
      style.copyWith(fontFamily: 'monospace', fontSize: 12);

  Widget _text(
    List<md.Node> nodes,
    TextStyle style, {
    TextAlign align = TextAlign.start,
  }) {
    final spans = _Spans(this);
    for (final n in nodes) {
      spans.add(n, style, null);
    }
    return Text.rich(TextSpan(children: spans.finish()), textAlign: align);
  }

  /// Whether the visible text [label] of a link already names [address].
  static bool _names(String label, String address) {
    final l = label.replaceAll(_marks, '').trim();
    return l == address || '$l/' == address;
  }

  TapGestureRecognizer _open(String address) =>
      _tap(() => ref.read(openExternalProvider)(address));

  TapGestureRecognizer _tap(void Function() onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _links.add(r);
    return r;
  }

  Widget _unverified(int i, String text, TextStyle style) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.assistantPanelUnverifiedTooltip,
      child: Container(
        key: Key('assistant.unverified.${widget.index}.$i'),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(3),
          border: Border(bottom: BorderSide(color: scheme.error, width: 2)),
        ),
        child: Text(
          text,
          style: style.copyWith(color: scheme.onErrorContainer),
        ),
      ),
    );
  }
}

/// Collects the spans of one paragraph.
class _Spans {
  _Spans(this._state);

  final _AnswerMarkdownState _state;
  final _spans = <InlineSpan>[];
  final _run = StringBuffer();

  /// Index of the unverified number that is open; `null` outside of one.
  int? _number;

  void add(md.Node node, TextStyle style, GestureRecognizer? link) {
    if (node is! md.Element) return _write(node.textContent, style, link);
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'br':
        _write('\n', style, link);
      case 'img':
        _write(node.attributes['alt'] ?? '', style, link);
      case 'code':
        _write(
          node.textContent,
          _state
              ._code(style)
              .copyWith(
                backgroundColor: Theme.of(_state.context)
                    .colorScheme
                    .surfaceContainerHighest,
              ),
          link,
        );
      case 'a':
        _link(node, children, style);
      default:
        final s = switch (node.tag) {
          'strong' => style.copyWith(fontWeight: FontWeight.bold),
          'em' => style.copyWith(fontStyle: FontStyle.italic),
          _ => style,
        };
        for (final c in children) {
          add(c, s, link);
        }
    }
  }

  void _link(md.Element node, List<md.Node> children, TextStyle style) {
    final target = (node.attributes['href'] ?? '')
        .replaceAll(_marks, '')
        .replaceAll(_encodedMarks, '');
    final address = webAddress(target);
    final onPage = _state.widget.onPage;
    if (address == null && onPage == null) {
      for (final c in children) {
        add(c, style, null);
      }
      return;
    }
    final s = style.copyWith(
      color: Theme.of(_state.context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    if (address == null) {
      final open = _state._tap(() => onPage!(target));
      for (final c in children) {
        add(c, s, open);
      }
      return;
    }
    final open = _state._open(address);
    for (final c in children) {
      add(c, s, open);
    }
    // The text of a link can say anything: show where it leads.
    if (!_AnswerMarkdownState._names(node.textContent, address)) {
      _write(' (${Uri.parse(address).host})', style, null);
    }
  }

  void _write(String text, TextStyle style, GestureRecognizer? link) {
    for (final c in text.codeUnits) {
      if (c < _closeMark || c > _lastMark) {
        _run.writeCharCode(c);
        continue;
      }
      _flush(style, link);
      _number = c == _closeMark ? null : c - _openMark;
    }
    _flush(style, link);
  }

  void _flush(TextStyle style, GestureRecognizer? link) {
    if (_run.isEmpty) return;
    final text = _run.toString();
    _run.clear();
    final n = _number;
    _spans.add(
      n == null
          ? TextSpan(text: text, style: style, recognizer: link)
          : WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: _state._unverified(n, text, style),
            ),
    );
  }

  List<InlineSpan> finish() => _spans;
}

/// A wide [child] (table, code) that scrolls sideways, with a bar where the mouse needs it.
class _Sideways extends StatefulWidget {
  const _Sideways({required this.child});

  final Widget child;

  @override
  State<_Sideways> createState() => _SidewaysState();
}

class _SidewaysState extends State<_Sideways> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: _controller,
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      child: widget.child,
    ),
  );
}
