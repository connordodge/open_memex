// WI #260 (B3, Spec #248 Req 31): the read view's pure block model, built
// from the `editor/` parsers only (`classifyLines`, `tokenizeInline`,
// `parseTable`, `split`/`splitNoteBody`/`splitDailyBody`,
// `parseTransclusions`, `parseAttachmentReference`, `isInlineImageName`),
// and the task toggle (`splitRows`, `toggleTask`). No Flutter imports.
import 'dart:math';

import '../../editor/attachment_ref.dart';
import '../../editor/editor_rows.dart';
import '../../editor/markdown_inline.dart';
import '../../editor/markdown_lines.dart';
import '../../editor/markdown_table.dart';
import '../../editor/segments.dart';

/// The kind of one read view block.
enum ReadBlockKind {
  /// `#`..`######` heading ([ReadBlock.level]).
  heading,

  /// A run of plain body lines.
  paragraph,

  /// A `-`, `*` or `+` item.
  bullet,

  /// An `N.` item ([ReadBlock.number]).
  numbered,

  /// A `- [ ]` / `- [x]` item ([ReadBlock.done], [ReadBlock.sourceRow]).
  task,

  /// A `>` line.
  quote,

  /// A fenced code block ([ReadBlock.text] is the code between the fences).
  code,

  /// A horizontal rule.
  rule,

  /// A markdown table ([ReadBlock.cells]).
  table,

  /// A transclusion/excerpt card ([ReadBlock.date], [ReadBlock.from],
  /// [ReadBlock.to]).
  transclusion,

  /// An inline image Attachment line ([ReadBlock.path], [ReadBlock.name]).
  image,

  /// Any other Attachment line, shown as a file row ([ReadBlock.path],
  /// [ReadBlock.name]).
  file,
}

/// The kind of one inline span of a block's text.
enum ReadSpanKind {
  text,
  code,
  wikilink,
  link,
  bold,
  italic,
  boldItalic,
  strike,
  tag,
}

/// One inline span: its [kind], the [text] it shows, and for a wikilink the
/// note title it links to, for a link the URL as written ([target]).
///
/// [sourceStart] and [sourceEnd] are where the span came from in the
/// markdown (WI #309, D15): the offset of its first shown character's
/// source, and the offset just past its last shown character's source, in
/// the text [readSpans] read plus its `base`. They are not part of `==` or
/// [hashCode], nor is [sourceOffsets].
class ReadSpan {
  const ReadSpan(
    this.kind,
    this.text, {
    this.target,
    this.sourceStart = 0,
    this.sourceEnd = 0,
    this.sourceOffsets,
  });

  final ReadSpanKind kind;
  final String text;
  final String? target;

  /// The source offset of the span's first shown character.
  final int sourceStart;

  /// The source offset just past the span's last shown character.
  final int sourceEnd;

  /// The source offset of each shown character of [text], when they do not
  /// follow one another from [sourceStart] (an escape's backslash or a
  /// paragraph's line break lies between two of them); null when they do.
  final List<int>? sourceOffsets;

  /// The source offset of shown character [index] of [text].
  int sourceOffsetAt(int index) => sourceOffsets?[index] ?? sourceStart + index;

  @override
  bool operator ==(Object other) =>
      other is ReadSpan &&
      other.kind == kind &&
      other.text == text &&
      other.target == target;

  @override
  int get hashCode => Object.hash(kind, text, target);

  @override
  String toString() => 'ReadSpan($kind, "$text", $target)';
}

/// One block of the read view, in body order.
class ReadBlock {
  const ReadBlock({
    required this.kind,
    this.text = '',
    this.spans = const [],
    this.level = 0,
    this.number,
    this.done = false,
    this.sourceRow,
    this.cells = const [],
    this.date,
    this.from,
    this.to,
    this.path,
    this.name,
    this.indent = 0,
    this.sourceStart = 0,
    this.sourceEnd = 0,
  });

  final ReadBlockKind kind;

  /// The block's text without its marker (a heading's, an item's, a quote's
  /// or a paragraph's text with inline markup as written; a code block's
  /// lines between its fences).
  final String text;

  /// [text] split into inline spans (empty for code, table, transclusion,
  /// image and file blocks).
  final List<ReadSpan> spans;

  /// A heading's level 1-6, else 0.
  final int level;

  /// A numbered item's number as written, else null.
  final String? number;

  /// Whether a task is checked.
  final bool done;

  /// The 0-based index of the block's (first) line in the note body it was
  /// built from. A task toggle edits that line.
  final int? sourceRow;

  /// A table's cells, header row first, each cell's text trimmed.
  final List<List<String>> cells;

  /// A transclusion's source day (`YYYY-MM-DD`), first and last block ids.
  final String? date;
  final String? from;
  final String? to;

  /// An image or file Attachment's decoded vault-relative path and name.
  final String? path;
  final String? name;

  /// An item's leading indentation in columns (a tab counts 4), else 0.
  final int indent;

  /// The offset, in the body without its footer (the person section), where
  /// the block's [text] starts: after an item's, a quote's or a heading's
  /// marker; a paragraph's first line's start; any other block's first
  /// line's start (WI #309, D15).
  final int sourceStart;

  /// The offset, in the body without its footer, just past the content of
  /// the block's last line (before its line break): where "the end of the
  /// block's last line" is (WI #309, D15).
  final int sourceEnd;
}

/// The offset in the body without its footer (the person section) of
/// position [shown] in [block]'s shown text (its spans' texts joined, as the
/// read view draws it): the source offset of the shown character at
/// [shown], or [ReadBlock.sourceEnd] once [shown] is at or past the shown
/// text's end (WI #309, Spec #299 Req 17).
int readSourceOffset(ReadBlock block, int shown) {
  var at = 0;
  for (final span in block.spans) {
    final length = span.text.length;
    if (shown < at + length) return span.sourceOffsetAt(max(shown - at, 0));
    at += length;
  }
  return block.sourceEnd;
}

/// The topics and tags of a note's footer, in order (Spec #248 Req 35).
typedef ReadFooter = ({List<String> topics, List<String> tags});

/// The footer of note body [contentMd]: a daily note's ([isDaily]) or the
/// Note footer, read by `splitDailyBody` / `splitNoteBody`.
ReadFooter readFooterOf(String contentMd, {required bool isDaily}) {
  final footer = isDaily ? splitDailyBody(contentMd) : splitNoteBody(contentMd);
  return (topics: footer.chips, tags: footer.tags);
}

/// The read view blocks of note body [contentMd], in body order. The Note
/// footer (a daily note's when [isDaily], else the Note footer) is not part
/// of the body and gives no block.
List<ReadBlock> buildReadBlocks(String contentMd, {required bool isDaily}) {
  final body = _withoutFooter(contentMd, isDaily: isDaily);
  final lines = classifyLines(body, atSegmentStart: true);
  final blocks = <ReadBlock>[];
  String content(MdLine line) => body.substring(line.start, line.contentEnd);
  String textOf(MdLine line) => body.substring(line.textStart, line.contentEnd);

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final row = i;
    switch (line.kind) {
      case MdLineKind.blank || MdLineKind.frontmatter || MdLineKind.fenceClose:
        i++;
      case MdLineKind.heading:
        final text = textOf(line);
        blocks.add(
          ReadBlock(
            kind: ReadBlockKind.heading,
            text: text,
            spans: readSpans(text, base: line.textStart),
            level: line.level,
            sourceRow: row,
            sourceStart: line.textStart,
            sourceEnd: line.contentEnd,
          ),
        );
        i++;
      case MdLineKind.bullet ||
          MdLineKind.numbered ||
          MdLineKind.task ||
          MdLineKind.quote:
        final text = textOf(line);
        blocks.add(
          ReadBlock(
            kind: _itemKinds[line.kind]!,
            text: text,
            spans: readSpans(text, base: line.textStart),
            number: line.number,
            done: line.done,
            sourceRow: row,
            indent: line.indent,
            sourceStart: line.textStart,
            sourceEnd: line.contentEnd,
          ),
        );
        i++;
      case MdLineKind.rule:
        blocks.add(
          ReadBlock(
            kind: ReadBlockKind.rule,
            sourceRow: row,
            sourceStart: line.start,
            sourceEnd: line.contentEnd,
          ),
        );
        i++;
      case MdLineKind.fenceOpen || MdLineKind.fenceInside:
        // classifyLines always opens a fence before its inside lines.
        var j = line.kind == MdLineKind.fenceOpen ? i + 1 : i;
        final code = <String>[];
        while (j < lines.length && lines[j].kind == MdLineKind.fenceInside) {
          code.add(content(lines[j]));
          j++;
        }
        final closed =
            j < lines.length && lines[j].kind == MdLineKind.fenceClose;
        // An unclosed fence runs to the end of the text: its last empty
        // line (after the final terminator) is no code.
        if (!closed && code.isNotEmpty && code.last.isEmpty) {
          code.removeLast();
        }
        blocks.add(
          ReadBlock(
            kind: ReadBlockKind.code,
            text: code.join('\n'),
            sourceRow: row,
            sourceStart: line.start,
            // The closing fence, else the last line the fence runs to.
            sourceEnd: lines[closed ? j : j - 1].contentEnd,
          ),
        );
        i = closed ? j + 1 : j;
      case MdLineKind.tableHeader:
        var j = i + 1;
        while (j < lines.length &&
            (lines[j].kind == MdLineKind.tableDelimiter ||
                lines[j].kind == MdLineKind.tableBody)) {
          j++;
        }
        final rowText = body.substring(line.start, lines[j - 1].contentEnd);
        final table = parseTable(rowText);
        if (table == null) {
          blocks.add(_paragraph(body, [line], row));
          i++;
          continue;
        }
        List<String> cells(List<TableCell> of) => [
          for (final c in of) c.text(rowText),
        ];
        blocks.add(
          ReadBlock(
            kind: ReadBlockKind.table,
            cells: [
              cells(table.header.cells),
              for (final b in table.body) cells(b.cells),
            ],
            sourceRow: row,
            sourceStart: line.start,
            sourceEnd: lines[j - 1].contentEnd,
          ),
        );
        i = j;
      case MdLineKind.plain ||
          MdLineKind.tableDelimiter ||
          MdLineKind.tableBody:
        final own = _lineBlock(body, line, row);
        if (own != null) {
          blocks.add(own);
          i++;
          continue;
        }
        // A paragraph: this line and the plain lines after it, up to a
        // blank line, another kind of line, or a card or Attachment line.
        final paragraph = <MdLine>[line];
        var j = i + 1;
        while (j < lines.length &&
            lines[j].kind == MdLineKind.plain &&
            _lineBlock(body, lines[j], j) == null) {
          paragraph.add(lines[j]);
          j++;
        }
        blocks.add(_paragraph(body, paragraph, row));
        i = j;
    }
  }
  return blocks;
}

const _itemKinds = {
  MdLineKind.bullet: ReadBlockKind.bullet,
  MdLineKind.numbered: ReadBlockKind.numbered,
  MdLineKind.task: ReadBlockKind.task,
  MdLineKind.quote: ReadBlockKind.quote,
};

/// The paragraph of [lines] of [body]: their contents joined by `\n`, each
/// shown line break mapped to the end of its source line (before a CRLF).
ReadBlock _paragraph(String body, List<MdLine> lines, int row) {
  final text = lines
      .map((l) => body.substring(l.start, l.contentEnd))
      .join('\n');
  // The source offset of each code unit of [text], then of its end.
  final offsets = <int>[
    for (final line in lines)
      for (var k = line.start; k <= line.contentEnd; k++) k,
  ];
  return ReadBlock(
    kind: ReadBlockKind.paragraph,
    text: text,
    spans: _readSpans(text, (k) => offsets[k]),
    sourceRow: row,
    sourceStart: lines.first.start,
    sourceEnd: lines.last.contentEnd,
  );
}

/// The block plain [line] of [body] is on its own, or null: exactly one
/// transclusion token (trailing spaces and `\r` aside) is a card, exactly
/// one Attachment reference (whitespace aside) an image or a file row.
ReadBlock? _lineBlock(String body, MdLine line, int row) {
  final content = body.substring(line.start, line.contentEnd);
  final trimmed = _trimLineEnd(content);
  final tokens = parseTransclusions(trimmed);
  if (tokens.length == 1 &&
      tokens.single.start == 0 &&
      tokens.single.end == trimmed.length) {
    final t = tokens.single;
    return ReadBlock(
      kind: ReadBlockKind.transclusion,
      date: t.date,
      from: t.from,
      to: t.to,
      sourceRow: row,
      sourceStart: line.start,
      sourceEnd: line.contentEnd,
    );
  }
  final ref = parseAttachmentReference(content.trim());
  if (ref == null) return null;
  final image =
      ref.kind == AttachmentRefKind.image && isInlineImageName(ref.target.name);
  return ReadBlock(
    kind: image ? ReadBlockKind.image : ReadBlockKind.file,
    path: ref.target.path,
    name: ref.target.name,
    sourceRow: row,
    sourceStart: line.start,
    sourceEnd: line.contentEnd,
  );
}

/// [body] without its footer: a daily note's from its first marker line
/// (`splitDailyBody`), a Note footer from its first marker line outside
/// fenced code (`split`).
String _withoutFooter(String body, {required bool isDaily}) {
  if (isDaily) {
    var start = 0;
    for (final line in body.split('\n')) {
      if (_trimLineEnd(line) == topicsMarker) return body.substring(0, start);
      start += line.length + 1;
    }
    return body;
  }
  final footer = split(
    body,
    isDaily: false,
  ).whereType<FooterSegment>().firstOrNull?.raw;
  return footer == null ? body : body.substring(0, body.length - footer.length);
}

/// [line] without trailing spaces and `\r`.
String _trimLineEnd(String line) {
  var end = line.length;
  while (end > 0 && (line[end - 1] == ' ' || line[end - 1] == '\r')) {
    end--;
  }
  return line.substring(0, end);
}

/// The inline spans of [text] (`tokenizeInline`), markers left out:
/// emphasis and strike give their kind to the text inside them, a
/// wikilink shows its alias or title and targets its title, a link shows
/// its text and targets its URL as written, a transclusion inside a line
/// shows its date and targets it, an escape shows the escaped character.
/// Adjacent text, emphasis or strike spans of one kind merge.
///
/// Each span's [ReadSpan.sourceStart] and [ReadSpan.sourceEnd] are offsets
/// into [text] plus [base].
List<ReadSpan> readSpans(String text, {int base = 0}) =>
    _readSpans(text, (k) => base + k);

/// [readSpans] of [text], whose code unit `k` came from source offset
/// `source(k)`.
List<ReadSpan> _readSpans(String text, int Function(int k) source) {
  final tokens = tokenizeInline(text);
  final out = <ReadSpan>[];
  var i = 0;

  List<int> range(int from, int to) => [
    for (var k = from; k < to; k++) source(k),
  ];

  // [offsets]: the source offset of each code unit of [shown].
  void add(ReadSpanKind kind, String shown, String? target, List<int> offsets) {
    if (shown.isEmpty) return;
    final last = out.lastOrNull;
    if (last != null &&
        last.kind == kind &&
        last.target == target &&
        _merges.contains(kind)) {
      out[out.length - 1] = _spanOf(kind, last.text + shown, target, [
        ..._offsetsOf(last),
        ...offsets,
      ]);
      return;
    }
    out.add(_spanOf(kind, shown, target, offsets));
  }

  void walk(int from, int to, ReadSpanKind kind) {
    var at = from;
    while (i < tokens.length && tokens[i].start < to) {
      final t = tokens[i++];
      if (t.start < at) continue;
      add(kind, text.substring(at, t.start), null, range(at, t.start));
      final shown = t.content.of(text);
      final shownAt = range(t.content.start, t.content.end);
      switch (t) {
        case WikilinkToken(:final target):
          add(ReadSpanKind.wikilink, shown, target, shownAt);
        case TransclusionLinkToken(:final date):
          add(ReadSpanKind.wikilink, date, date, shownAt);
        case LinkToken(:final url):
          // The link's text with its inline markers left out.
          final inner = _readSpans(shown, (k) => source(t.content.start + k));
          add(ReadSpanKind.link, inner.map((s) => s.text).join(), url, [
            for (final s in inner) ..._offsetsOf(s),
          ]);
        case _ when t.kind == InlineTokenKind.codeSpan:
          add(ReadSpanKind.code, shown, null, shownAt);
        case _ when t.kind == InlineTokenKind.tag:
          add(ReadSpanKind.tag, shown, null, shownAt);
        case _ when t.kind == InlineTokenKind.escape:
          add(kind, shown, null, shownAt);
        case _:
          walk(t.content.start, t.content.end, _emphasis[t.kind]!);
      }
      // Tokens nested in one the walk did not enter are left out.
      while (i < tokens.length && tokens[i].start < t.end) {
        i++;
      }
      at = t.end;
    }
    add(kind, text.substring(at, to), null, range(at, to));
  }

  walk(0, text.length, ReadSpanKind.text);
  return out;
}

/// The span of [kind] showing [text] (not empty), whose code units came
/// from source [offsets], one each.
ReadSpan _spanOf(
  ReadSpanKind kind,
  String text,
  String? target,
  List<int> offsets,
) {
  final start = offsets.first;
  var consecutive = true;
  for (var k = 1; k < offsets.length; k++) {
    if (offsets[k] != start + k) {
      consecutive = false;
      break;
    }
  }
  return ReadSpan(
    kind,
    text,
    target: target,
    sourceStart: start,
    sourceEnd: offsets.last + 1,
    sourceOffsets: consecutive ? null : List.unmodifiable(offsets),
  );
}

/// The source offset of each shown code unit of [span].
List<int> _offsetsOf(ReadSpan span) => [
  for (var k = 0; k < span.text.length; k++) span.sourceOffsetAt(k),
];

const _merges = {
  ReadSpanKind.text,
  ReadSpanKind.bold,
  ReadSpanKind.italic,
  ReadSpanKind.boldItalic,
  ReadSpanKind.strike,
};

const _emphasis = {
  InlineTokenKind.bold: ReadSpanKind.bold,
  InlineTokenKind.italic: ReadSpanKind.italic,
  InlineTokenKind.boldItalic: ReadSpanKind.boldItalic,
  InlineTokenKind.strike: ReadSpanKind.strike,
};

/// The URL schemes a read view link tap opens (lead ruling Q4, as desktop).
const Set<String> _openableSchemes = {'http', 'https', 'mailto'};

/// Whether a tap on a link to [url] opens it: its scheme, compared
/// case-insensitively, is http, https or mailto (lead ruling Q4). Any other
/// scheme (`openmemex:`, `javascript:`, `tel:`, a custom one) or a URL with
/// no scheme opens nothing.
bool isOpenableUrl(String url) {
  final colon = url.indexOf(':');
  return colon > 0 &&
      _openableSchemes.contains(url.substring(0, colon).toLowerCase());
}

/// [contentMd] with the task on its line [sourceRow] toggled (`toggleTask`
/// on that line's `splitRows` row: only the box character changes), or
/// null when that line is no task.
String? toggleTaskAt(String contentMd, int sourceRow) {
  final lines = classifyLines(contentMd, atSegmentStart: true);
  if (sourceRow < 0 || sourceRow >= lines.length) return null;
  final line = lines[sourceRow];
  if (line.kind != MdLineKind.task) return null;
  final row = splitRows(
    contentMd,
    atSegmentStart: true,
  ).where((r) => r.start == line.start).firstOrNull;
  final edit = row == null ? null : toggleTask(contentMd, row);
  if (edit == null) return null;
  return contentMd.replaceRange(edit.start, edit.end, edit.replacement);
}

/// The text of [body]'s first line holding a wikilink to [title], its
/// marker and inline markers left out (a backlink's excerpt, ruling Q2),
/// or null when no line holds one.
String? linkingLineOf(String body, String title) {
  for (final line in classifyLines(body, atSegmentStart: true)) {
    final text = body.substring(line.textStart, line.contentEnd);
    final links = tokenizeInline(text).whereType<WikilinkToken>();
    if (links.any((t) => t.target == title)) {
      return readSpans(text).map((s) => s.text).join().trim();
    }
  }
  return null;
}
