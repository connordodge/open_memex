// WI #302 (Spec #299 Reqs 4, 5, 7-9, 13, 20, 21; rulings D7, D8, D13): the
// mobile editor's pure live-preview model.
//
// Pure Dart: no `package:flutter`, no `dart:ui` (D13). Built over the shared
// parsers in `lib/src/editor/` (`classifyLines`, `tokenizeInline`,
// `bareUrlRanges`, `tag_grammar`, `attachment_ref`, `markdown_table`,
// `parseTransclusions`) and `isOpenableUrl` from `mobile/read/read_blocks.dart`;
// never forks them. Every offset is a UTF-16 code-unit offset into the text
// last passed to [LivePreviewModel.update] (the field's person section).
//
// #304 (the controller) may extend this file.

import 'dart:collection' show ListBase;
import 'dart:math' as math;

import '../../editor/attachment_ref.dart';
import '../../editor/editor_rows.dart';
import '../../editor/markdown_inline.dart';
import '../../editor/markdown_lines.dart';
import '../../editor/markdown_table.dart';
import '../../editor/segments.dart' show parseTransclusions;
import '../read/read_blocks.dart' show isOpenableUrl;

/// What one line of the person section is, for live preview.
enum PreviewLineKind {
  /// Empty or whitespace-only.
  blank,

  /// Paragraph text (and anything no other kind takes).
  plain,

  /// `#`..`######` + one space ([MdLine.level] 1-6).
  heading,

  /// A bullet, numbered or task item ([MdLine.kind] says which; the marker
  /// itself is #303's).
  listItem,

  /// A `>` quote line (its marker is #303's).
  quote,

  /// A horizontal rule line.
  rule,

  /// A fenced code block's opening line.
  fenceOpen,

  /// A line inside a fenced code block: no tokens, nothing hidden.
  fenceInside,

  /// A fenced code block's closing line.
  fenceClose,

  /// A table's header line.
  tableHeader,

  /// A table's delimiter line.
  tableDelimiter,

  /// A table body line.
  tableBody,

  /// A line holding exactly one image Attachment reference (png, jpg, jpeg,
  /// gif, webp), whitespace aside: the read view's image-line rule.
  imageLine,

  /// A line holding exactly one transclusion, trailing spaces aside.
  transclusionLine,

  /// Leading frontmatter (`classifyLines` with `atSegmentStart: true`): no
  /// tokens, nothing hidden.
  frontmatter,
}

/// The kind of an inline token (Spec #299 Req 7).
enum PreviewTokenKind {
  bold,
  italic,
  boldItalic,
  strike,
  code,

  /// `[text](url)` whose url is not an Attachment path.
  link,

  /// An inline Attachment reference (`[name](objects/…)`, `![name](objects/…)`).
  attachment,
  wikilink,
  transclusion,

  /// `#tag`: nothing hides.
  tag,

  /// A bare http, https or mailto URL: nothing hides.
  bareUrl,
}

/// One inline token. Ranges are absolute offsets into the model's text.
class PreviewToken {
  const PreviewToken({
    required this.kind,
    required this.span,
    required this.hidden,
    required this.shown,
    this.target,
    this.followable = false,
  });

  final PreviewTokenKind kind;

  /// The whole token, markup included.
  final InlineRange span;

  /// The token's markup: sorted, disjoint, non-empty, inside [span]. Empty
  /// for a tag and a bare URL. [LivePreviewModel.hiddenRanges] draws it at
  /// zero width while the token is not revealed, except on a table line
  /// (nothing in a table hides, Req 5) and on an image or transclusion line
  /// (the line's own reveal decides there).
  final List<InlineRange> hidden;

  /// The text shown while not revealed: a wikilink's alias, else its title;
  /// a link's text; an emphasis run's content; the whole span for a tag or a
  /// bare URL.
  final InlineRange shown;

  /// The URL as written (link, attachment, bare URL), the note title (a
  /// wikilink's trimmed title, a transclusion's date) or the tag name
  /// (without `#`, as written); null for emphasis, strike and code.
  final String? target;

  /// Whether a tap on the hidden token follows it (L15): a wikilink, a
  /// transclusion, a tag, and a link or bare URL `isOpenableUrl` accepts.
  /// Never an attachment.
  final bool followable;

  @override
  String toString() =>
      'PreviewToken(${kind.name}, $span, hidden $hidden, shown $shown, '
      '$target, followable $followable)';
}

/// One classified line. Offsets are absolute.
class PreviewLine {
  const PreviewLine({
    required this.kind,
    required this.md,
    this.tokens = const [],
    this.hidden = const [],
    this.image,
    this.cells = const [],
    this.pipes = const [],
  });

  final PreviewLineKind kind;

  /// The shared parser's classification of this line, offsets absolute.
  final MdLine md;

  int get start => md.start;
  int get contentEnd => md.contentEnd;
  int get end => md.end;

  /// The line's inline tokens, sorted by start (an outer token before the
  /// tokens nested in it). A heading, item or quote line's tokens come from
  /// its text after the marker; a table line's from each cell; a fence,
  /// rule, blank or frontmatter line has none.
  final List<PreviewToken> tokens;

  /// The line construct's markup hidden while the line is not revealed: a
  /// heading's `#`s and the space after them, a fence or rule line's
  /// content, an image line's content, a transclusion line's `![[`, `#^id`
  /// and `]]`. Never a terminator, never a list or quote marker.
  final List<InlineRange> hidden;

  /// The image Attachment reference of an [PreviewLineKind.imageLine].
  final AttachmentRef? image;

  /// A table line's cells (trimmed text ranges); empty off tables.
  final List<InlineRange> cells;

  /// A table line's cell-splitting `|` offsets; empty off tables.
  final List<int> pipes;
}

/// The live-preview model of one field's text (Spec #299 Reqs 4-9, 20-21).
///
/// [update] brings it to a text, reusing each line's cached result keyed by
/// the line's text and its `classifyLines` kind (which carries the fence,
/// table and frontmatter state the line is in). The queries answer for the
/// text last passed to [update].
///
/// Selections: a selection whose start is below 0 or whose end is past the
/// text's length is treated as no selection.
class LivePreviewModel {
  LivePreviewModel();

  /// Test-only work counter: each line whose result the model computes
  /// (rather than serving it from its cache) adds one. Never read by
  /// production code.
  static int debugLinesParsed = 0;

  String _text = '';
  bool _updated = false;

  /// `classifyLines` of [_text], one per line.
  List<MdLine> _md = const [];

  /// Each line's line-local result, parallel to [_md].
  List<_LineResult> _results = const [];

  /// The results of the last update, by `MdLineKind.index`, then line text.
  List<Map<String, _LineResult>> _cache = const [];

  // Derived lazily from [_md] and [_results]; reset by [update].
  _LinesView? _lines;
  List<PreviewToken>? _tokens;
  List<InlineRange>? _baseHidden;
  List<int>? _baseIndex;
  List<_FenceBlock>? _fences;

  /// Brings the model to [text]. Unchanged text parses nothing; an edit
  /// parses only the lines it changed, plus the lines whose fence or table
  /// state it changed. The result always equals a fresh model's.
  void update(String text) {
    if (_updated && text == _text) return;
    final md = classifyLines(text, atSegmentStart: true);
    final next = [
      for (var k = 0; k < MdLineKind.values.length; k++)
        <String, _LineResult>{},
    ];
    final old = _cache;
    final results = <_LineResult>[];
    for (final line in md) {
      final content = text.substring(line.start, line.contentEnd);
      final k = line.kind.index;
      final result =
          next[k][content] ??
          (old.isEmpty ? null : old[k][content]) ??
          _parseLine(content, line);
      next[k][content] = result;
      results.add(result);
    }
    _text = text;
    _updated = true;
    _md = md;
    _results = results;
    _cache = next;
    _lines = null;
    _tokens = null;
    _baseHidden = null;
    _baseIndex = null;
    _fences = null;
  }

  /// The text last passed to [update] (`''` before the first).
  String get text => _text;

  /// Every line, in order, covering the whole text. Each line is built on
  /// first read.
  List<PreviewLine> get lines => _view();

  /// Every line's tokens, in text order.
  List<PreviewToken> get tokens => _tokens ??= List.unmodifiable([
    for (var i = 0; i < _md.length; i++) ..._line(i).tokens,
  ]);

  /// The tokens revealed for [selection] while [focused] (Req 7): a collapsed
  /// caret inside or at either end of the token's span, or a range selection
  /// that overlaps or touches it. None without focus or selection.
  List<PreviewToken> revealedTokens({
    SegmentSelection? selection,
    required bool focused,
  }) {
    final sel = _bounds(selection, focused);
    if (sel == null) return const [];
    final (s, e) = sel;
    final (first, last) = _touched(s, e);
    return [
      for (var i = first; i <= last; i++)
        for (final t in _line(i).tokens)
          if (_reveals(s, e, t.span.start, t.span.end)) t,
    ];
  }

  /// The indices of the lines whose line markup is revealed (Req 8): a
  /// heading, rule, image or transclusion line the selection touches; both
  /// fence lines of a block when it touches any line from the opening to the
  /// closing fence (to the text's end for an unclosed fence, whose one fence
  /// line reveals). None without focus or selection. A selection touches a
  /// line when its start is at or before the line's content end and its end
  /// is at or after the line's start. In ascending order.
  Set<int> revealedLines({SegmentSelection? selection, required bool focused}) {
    final sel = _bounds(selection, focused);
    if (sel == null) return const {};
    final (s, e) = sel;
    return {..._revealedLines(s, e)};
  }

  /// The ranges drawn at zero width for [selection] and [focused]: sorted,
  /// disjoint (two may touch), non-empty and inside [text]. Each line
  /// construct's [PreviewLine.hidden] while its line is not revealed, and
  /// each token's [PreviewToken.hidden] while it is not revealed; never a
  /// table line's text, a terminator or a list or quote marker.
  List<InlineRange> hiddenRanges({
    SegmentSelection? selection,
    required bool focused,
  }) {
    final base = _base();
    final sel = _bounds(selection, focused);
    if (sel == null) return base;
    final (s, e) = sel;
    final (first, last) = _touched(s, e);
    final revealed = _revealedLines(s, e);
    final affected = <int>{
      for (var i = first; i <= last; i++) i,
      ...revealed,
    }.toList()..sort();
    if (affected.isEmpty) return base;
    final index = _baseIndex!;
    final out = <InlineRange>[];
    var from = 0;
    for (final i in affected) {
      out
        ..addAll(base.getRange(index[from], index[i]))
        ..addAll(_lineHidden(i, s, e, lineRevealed: revealed.contains(i)));
      from = i + 1;
    }
    out.addAll(base.getRange(index[from], base.length));
    return out;
  }

  /// The innermost token whose span holds the code unit at [offset]
  /// (`start <= offset < end`), or null.
  PreviewToken? tokenAt(int offset) {
    if (offset < 0 || offset >= _text.length || _md.isEmpty) return null;
    final i = _lastStartingAtOrBefore(offset);
    final line = _md[i];
    final local = offset - line.start;
    // Tokens are sorted by start, so the last one holding the offset is the
    // innermost.
    int? at;
    for (final (k, t) in _results[i].tokens.indexed) {
      if (t.span.start <= local && local < t.span.end) at = k;
    }
    return at == null ? null : _line(i).tokens[at];
  }

  /// The absolute line [i], built once per update.
  PreviewLine _line(int i) => _view()[i];

  _LinesView _view() => _lines ??= _LinesView(_md, _results);

  /// `(start, end)` of [selection] while [focused], or null when nothing
  /// can reveal.
  (int, int)? _bounds(SegmentSelection? selection, bool focused) {
    if (!focused || selection == null || _md.isEmpty) return null;
    if (selection.start < 0 || selection.end > _text.length) return null;
    return (selection.start, selection.end);
  }

  /// Whether a selection `[s, e]` reveals a token or touches a line
  /// `[start, end]`: it overlaps or touches it.
  static bool _reveals(int s, int e, int start, int end) =>
      s <= end && e >= start;

  /// The first and last index of the lines `[s, e]` touches (first > last
  /// when none: a caret between a `\r\n`'s two code units).
  (int, int) _touched(int s, int e) {
    // First line whose content end is at or after s.
    var lo = 0;
    var hi = _md.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_md[mid].contentEnd < s) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo, _lastStartingAtOrBefore(e));
  }

  /// The last line starting at or before [offset] (0 when none does).
  int _lastStartingAtOrBefore(int offset) {
    var lo = 0;
    var hi = _md.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_md[mid].start <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return math.max(lo - 1, 0);
  }

  /// The sorted indices of the lines revealed for `[s, e]` (Req 8).
  List<int> _revealedLines(int s, int e) {
    final (first, last) = _touched(s, e);
    final out = <int>[
      for (var i = first; i <= last; i++)
        if (_results[i].kind
            case PreviewLineKind.heading ||
                PreviewLineKind.rule ||
                PreviewLineKind.imageLine ||
                PreviewLineKind.transclusionLine)
          i,
    ];
    if (first > last) return out;
    for (final block in _fenceBlocks()) {
      if (block.open > last) break;
      if (block.last < first) continue;
      out.add(block.open);
      final close = block.close;
      if (close != null) out.add(close);
    }
    return out..sort();
  }

  /// Every fenced block, in order.
  List<_FenceBlock> _fenceBlocks() {
    final cached = _fences;
    if (cached != null) return cached;
    final out = <_FenceBlock>[];
    for (var open = 0; open < _md.length; open++) {
      if (_md[open].kind != MdLineKind.fenceOpen) continue;
      var next = open + 1;
      while (next < _md.length && _md[next].kind == MdLineKind.fenceInside) {
        next++;
      }
      final closed =
          next < _md.length && _md[next].kind == MdLineKind.fenceClose;
      out.add(
        _FenceBlock(
          open: open,
          close: closed ? next : null,
          last: closed ? next : next - 1,
        ),
      );
      open = next - (closed ? 0 : 1);
    }
    return _fences = out;
  }

  /// The hidden ranges with nothing revealed, and [_baseIndex]: line i's
  /// ranges are `base[index[i]..index[i + 1])`.
  List<InlineRange> _base() {
    final cached = _baseHidden;
    if (cached != null) return cached;
    final base = <InlineRange>[];
    final index = List<int>.filled(_md.length + 1, 0);
    for (var i = 0; i < _md.length; i++) {
      index[i] = base.length;
      base.addAll(_lineHidden(i, null, null, lineRevealed: false));
    }
    index[_md.length] = base.length;
    _baseIndex = index;
    return _baseHidden = List.unmodifiable(base);
  }

  /// Line [i]'s hidden ranges, absolute and sorted: its line markup unless
  /// [lineRevealed], and the markup of each token `[s, e]` does not reveal
  /// (every token when [s] is null).
  List<InlineRange> _lineHidden(
    int i,
    int? s,
    int? e, {
    required bool lineRevealed,
  }) {
    final result = _results[i];
    final by = _md[i].start;
    final out = <InlineRange>[
      if (!lineRevealed)
        for (final h in result.hidden) _shift(h, by),
    ];
    if (result.tokensHide) {
      for (final t in result.tokens) {
        if (s != null && _reveals(s, e!, t.span.start + by, t.span.end + by)) {
          continue;
        }
        for (final h in t.hidden) {
          out.add(_shift(h, by));
        }
      }
    }
    if (out.length > 1) out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }
}

/// [LivePreviewModel.lines] for one update: each line built on first read.
/// A later update leaves it as it was.
class _LinesView extends ListBase<PreviewLine> {
  _LinesView(this._md, this._results)
    : _built = List<PreviewLine?>.filled(_md.length, null);

  final List<MdLine> _md;
  final List<_LineResult> _results;
  final List<PreviewLine?> _built;

  @override
  int get length => _md.length;

  @override
  set length(int value) => throw UnsupportedError('unmodifiable');

  @override
  PreviewLine operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return _built[index] ??= _results[index].at(_md[index]);
  }

  @override
  void operator []=(int index, PreviewLine value) =>
      throw UnsupportedError('unmodifiable');
}

/// One fenced block: its opening line, its closing line (null when
/// unclosed) and its last line.
class _FenceBlock {
  const _FenceBlock({
    required this.open,
    required this.close,
    required this.last,
  });

  final int open;
  final int? close;
  final int last;
}

/// One line's result with line-local offsets (0 = the line's start): a pure
/// function of the line's text and its `MdLineKind`, so one result serves
/// every line with the same text and kind, wherever it is.
class _LineResult {
  _LineResult({
    required this.kind,
    List<InlineRange> hidden = const [],
    List<PreviewToken> tokens = const [],
    this.image,
    List<InlineRange> cells = const [],
    List<int> pipes = const [],
  }) : hidden = List.unmodifiable(hidden),
       tokens = List.unmodifiable(tokens),
       cells = List.unmodifiable(cells),
       pipes = List.unmodifiable(pipes);

  final PreviewLineKind kind;
  final List<InlineRange> hidden;
  final List<PreviewToken> tokens;
  final AttachmentRef? image;
  final List<InlineRange> cells;
  final List<int> pipes;

  /// Whether the tokens' own markup hides: not on a table line (Req 5), nor
  /// on an image or transclusion line, where [hidden] covers it.
  bool get tokensHide => switch (kind) {
    PreviewLineKind.tableHeader ||
    PreviewLineKind.tableDelimiter ||
    PreviewLineKind.tableBody ||
    PreviewLineKind.imageLine ||
    PreviewLineKind.transclusionLine => false,
    _ => true,
  };

  /// This result as the absolute line [md].
  PreviewLine at(MdLine md) {
    final by = md.start;
    return PreviewLine(
      kind: kind,
      md: md,
      tokens: by == 0
          ? tokens
          : List.unmodifiable([for (final t in tokens) _shiftToken(t, by)]),
      hidden: by == 0
          ? hidden
          : List.unmodifiable([for (final h in hidden) _shift(h, by)]),
      image: image,
      cells: by == 0
          ? cells
          : List.unmodifiable([for (final c in cells) _shift(c, by)]),
      pipes: by == 0
          ? pipes
          : List.unmodifiable([for (final p in pipes) p + by]),
    );
  }
}

InlineRange _shift(InlineRange r, int by) =>
    InlineRange(r.start + by, r.end + by);

PreviewToken _shiftToken(PreviewToken t, int by) => PreviewToken(
  kind: t.kind,
  span: _shift(t.span, by),
  hidden: List.unmodifiable([for (final h in t.hidden) _shift(h, by)]),
  shown: _shift(t.shown, by),
  target: t.target,
  followable: t.followable,
);

/// Computes one line's result: [content] is its text (no terminator), [md]
/// its classification (absolute offsets). Counts in
/// [LivePreviewModel.debugLinesParsed].
_LineResult _parseLine(String content, MdLine md) {
  LivePreviewModel.debugLinesParsed++;
  final textStart = md.textStart - md.start;
  final whole = [if (content.isNotEmpty) InlineRange(0, content.length)];
  switch (md.kind) {
    case MdLineKind.heading:
      return _LineResult(
        kind: PreviewLineKind.heading,
        hidden: [
          if (md.separatorEnd > md.markerStart)
            InlineRange(md.markerStart - md.start, md.separatorEnd - md.start),
        ],
        tokens: _inline(content, textStart, content.length),
      );
    case MdLineKind.bullet || MdLineKind.numbered || MdLineKind.task:
      return _LineResult(
        kind: PreviewLineKind.listItem,
        tokens: _inline(content, textStart, content.length),
      );
    case MdLineKind.quote:
      return _LineResult(
        kind: PreviewLineKind.quote,
        tokens: _inline(content, textStart, content.length),
      );
    case MdLineKind.plain:
      return _plainLine(content);
    case MdLineKind.rule:
      return _LineResult(kind: PreviewLineKind.rule, hidden: whole);
    case MdLineKind.fenceOpen:
      return _LineResult(kind: PreviewLineKind.fenceOpen, hidden: whole);
    case MdLineKind.fenceClose:
      return _LineResult(kind: PreviewLineKind.fenceClose, hidden: whole);
    case MdLineKind.fenceInside:
      return _LineResult(kind: PreviewLineKind.fenceInside);
    case MdLineKind.blank:
      return _LineResult(kind: PreviewLineKind.blank);
    case MdLineKind.frontmatter:
      return _LineResult(kind: PreviewLineKind.frontmatter);
    case MdLineKind.tableHeader:
      return _tableLine(content, PreviewLineKind.tableHeader);
    case MdLineKind.tableDelimiter:
      return _tableLine(content, PreviewLineKind.tableDelimiter);
    case MdLineKind.tableBody:
      return _tableLine(content, PreviewLineKind.tableBody);
  }
}

/// A plain line: a transclusion line, an image line or paragraph text, by
/// the read view's line rule (`read_blocks.dart` `_lineBlock`): exactly one
/// transclusion (trailing spaces and `\r` aside) is a transclusion line;
/// exactly one Attachment reference (whitespace aside) of the image kind
/// with an inline image name is an image line.
_LineResult _plainLine(String content) {
  final tokens = _inline(content, 0, content.length);
  final trimmed = _trimLineEnd(content);
  final excerpts = parseTransclusions(trimmed);
  if (excerpts.length == 1 &&
      excerpts.single.start == 0 &&
      excerpts.single.end == trimmed.length) {
    for (final t in tokens) {
      if (t.kind == PreviewTokenKind.transclusion) {
        return _LineResult(
          kind: PreviewLineKind.transclusionLine,
          hidden: t.hidden,
          tokens: tokens,
        );
      }
    }
  }
  final ref = parseAttachmentReference(content.trim());
  if (ref != null &&
      ref.kind == AttachmentRefKind.image &&
      isInlineImageName(ref.target.name)) {
    return _LineResult(
      kind: PreviewLineKind.imageLine,
      hidden: [InlineRange(0, content.length)],
      tokens: tokens,
      image: ref,
    );
  }
  return _LineResult(kind: PreviewLineKind.plain, tokens: tokens);
}

/// A table line (Spec #197): its cells and cell-splitting `|`s from the one
/// cell splitter, and its cells' tokens (none on a delimiter line).
_LineResult _tableLine(String content, PreviewLineKind kind) {
  final split = splitTableLine(content);
  return _LineResult(
    kind: kind,
    cells: [for (final c in split.cells) InlineRange(c.start, c.end)],
    pipes: split.pipes,
    tokens: [
      if (kind != PreviewLineKind.tableDelimiter)
        for (final c in split.cells) ..._inline(content, c.start, c.end),
    ],
  );
}

/// [line] without trailing spaces and `\r` (as the read view's line rule).
String _trimLineEnd(String line) {
  var end = line.length;
  while (end > 0 && (line[end - 1] == ' ' || line[end - 1] == '\r')) {
    end--;
  }
  return line.substring(0, end);
}

/// The scheme a bare URL starts with (as `bareUrlRanges` matches it).
final RegExp _urlScheme = RegExp(r'https?://|mailto:', caseSensitive: false);

/// Sentence punctuation that never ends a bare URL (as `bareUrlRanges`).
const String _urlTrailing = '.,;:!?';

/// The tokens of `[from, to)` of the line [content], line-local, sorted by
/// start (an outer token before the tokens nested in it): `tokenizeInline`'s
/// tokens (escapes left out) and the bare URLs of `bareUrlRanges`.
///
/// A bare URL never starts inside another token's markup or inside a code
/// span, wikilink, transclusion, tag, link or attachment reference (so a URL
/// used as link text is part of the link, never a token of its own). It wins
/// over emphasis and strike: one whose opening marker falls inside the URL
/// is left out, and the URL keeps its whole target. It is cut short where
/// any other token starts, or where an emphasis or strike that opened before
/// it closes.
List<PreviewToken> _inline(String content, int from, int to) {
  if (from >= to) return const [];
  final stretch = content.substring(from, to);
  final all = <PreviewToken>[
    for (final t in tokenizeInline(
      stretch,
      before: unitBeforeInLine(content, from),
    ))
      ?_token(t, stretch, from),
  ];
  if (!stretch.contains(':')) return all;
  final found = bareUrlRanges(stretch);
  if (found.isEmpty) return all;
  // Line-local ranges a bare URL may not enter, first from every token but
  // emphasis and strike.
  final blocks = <InlineRange>[];
  for (final token in all) {
    if (_isEmphasis(token.kind)) continue;
    blocks.addAll(token.hidden);
    if (token.kind
        case PreviewTokenKind.code ||
            PreviewTokenKind.wikilink ||
            PreviewTokenKind.transclusion ||
            PreviewTokenKind.tag ||
            PreviewTokenKind.link ||
            PreviewTokenKind.attachment) {
      blocks.add(token.span);
    }
  }
  // The stretch of each URL those leave it, line-local.
  final claimed = <InlineRange>[];
  for (final url in found) {
    final start = url.start + from;
    if (blocks.any((b) => b.start <= start && start < b.end)) continue;
    var end = url.end + from;
    for (final b in blocks) {
      if (start < b.start && b.start < end) end = b.start;
    }
    claimed.add(InlineRange(start, end));
  }
  final out = <PreviewToken>[];
  for (final token in all) {
    if (_isEmphasis(token.kind)) {
      final opener = token.span.start;
      if (claimed.any((u) => u.start <= opener && opener < u.end)) continue;
      blocks.addAll(token.hidden);
    }
    out.add(token);
  }
  var urls = false;
  for (final url in claimed) {
    final start = url.start;
    var end = url.end;
    for (final b in blocks) {
      if (start < b.start && b.start < end) end = b.start;
    }
    final schemeEnd = _urlScheme.matchAsPrefix(content, start)?.end;
    if (schemeEnd == null) continue;
    while (end > schemeEnd && _urlTrailing.contains(content[end - 1])) {
      end--;
    }
    if (end <= schemeEnd) continue;
    final span = InlineRange(start, end);
    final target = span.of(content);
    urls = true;
    out.add(
      PreviewToken(
        kind: PreviewTokenKind.bareUrl,
        span: span,
        hidden: const [],
        shown: span,
        target: target,
        followable: isOpenableUrl(target),
      ),
    );
  }
  if (urls) {
    out.sort((a, b) {
      final byStart = a.span.start.compareTo(b.span.start);
      return byStart != 0 ? byStart : b.span.end.compareTo(a.span.end);
    });
  }
  return out;
}

/// Whether [kind] is emphasis or strike, which a bare URL wins over.
bool _isEmphasis(PreviewTokenKind kind) =>
    kind == PreviewTokenKind.bold ||
    kind == PreviewTokenKind.italic ||
    kind == PreviewTokenKind.boldItalic ||
    kind == PreviewTokenKind.strike;

/// The preview token of the inline token [t] of [stretch], shifted by
/// [by]; null for an escape.
PreviewToken? _token(InlineToken t, String stretch, int by) {
  final span = _shift(t.span, by);
  final shown = _shift(t.content, by);
  final hidden = [
    for (final m in t.markers)
      if (!m.isEmpty) _shift(m, by),
  ];
  PreviewToken make(
    PreviewTokenKind kind, {
    String? target,
    bool followable = false,
  }) => PreviewToken(
    kind: kind,
    span: span,
    hidden: List.unmodifiable(hidden),
    shown: shown,
    target: target,
    followable: followable,
  );
  switch (t) {
    case WikilinkToken(:final target):
      return make(PreviewTokenKind.wikilink, target: target, followable: true);
    case TransclusionLinkToken(:final date):
      return make(
        PreviewTokenKind.transclusion,
        target: date,
        followable: true,
      );
    case LinkToken(:final url):
      if (parseAttachmentReference(t.span.of(stretch)) != null) {
        return make(PreviewTokenKind.attachment, target: url);
      }
      return make(
        PreviewTokenKind.link,
        target: url,
        followable: isOpenableUrl(url),
      );
    default:
      switch (t.kind) {
        case InlineTokenKind.tag:
          return make(
            PreviewTokenKind.tag,
            target: t.span.of(stretch).substring(1),
            followable: true,
          );
        case InlineTokenKind.codeSpan:
          return make(PreviewTokenKind.code);
        case InlineTokenKind.bold:
          return make(PreviewTokenKind.bold);
        case InlineTokenKind.italic:
          return make(PreviewTokenKind.italic);
        case InlineTokenKind.boldItalic:
          return make(PreviewTokenKind.boldItalic);
        case InlineTokenKind.strike:
          return make(PreviewTokenKind.strike);
        case InlineTokenKind.escape ||
            InlineTokenKind.wikilink ||
            InlineTokenKind.transclusion ||
            InlineTokenKind.link:
          return null;
      }
  }
}
