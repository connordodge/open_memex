// WI #260 (B3, Spec #248 Req 31): the read view's pure block model, built
// from the `editor/` parsers only (`classifyLines`, `tokenizeInline`,
// `parseTable`, `splitRows`, `split`/`splitNoteBody`/`splitDailyBody`,
// `parseAttachmentReference`, `isInlineImageName`). No Flutter imports.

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
class ReadSpan {
  const ReadSpan(this.kind, this.text, {this.target});

  final ReadSpanKind kind;
  final String text;
  final String? target;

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

  /// For an item (bullet, numbered, task, quote): the 0-based index of its
  /// line in the note body it was built from. A task toggle edits that line.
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
}

/// The read view blocks of note body [contentMd], in body order. The Note
/// footer (a daily note's when [isDaily], else the Note footer) is not part
/// of the body and gives no block.
List<ReadBlock> buildReadBlocks(String contentMd, {required bool isDaily}) =>
    const [];
