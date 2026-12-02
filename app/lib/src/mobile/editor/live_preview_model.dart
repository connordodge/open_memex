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

import '../../editor/attachment_ref.dart';
import '../../editor/editor_rows.dart';
import '../../editor/markdown_inline.dart';
import '../../editor/markdown_lines.dart';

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

  /// Leading frontmatter (`classifyLines` with `atSegmentStart: true`).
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

  /// The markup drawn at zero width while the token is not revealed: sorted,
  /// disjoint, inside [span]. Empty for a tag and a bare URL.
  final List<InlineRange> hidden;

  /// The text shown while not revealed: a wikilink's alias, else its title;
  /// a link's text; an emphasis run's content; the whole span for a tag or a
  /// bare URL.
  final InlineRange shown;

  /// The URL as written (link, attachment, bare URL), the note title (a
  /// wikilink's trimmed title, a transclusion's date) or the tag name
  /// (without `#`); null for emphasis, strike and code.
  final String? target;

  /// Whether a tap on the hidden token follows it (L15): a wikilink, a
  /// transclusion, a tag, and a link or bare URL `isOpenableUrl` accepts.
  final bool followable;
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
  /// tokens nested in it).
  final List<PreviewToken> tokens;

  /// The line construct's markup hidden while the line is not revealed: a
  /// heading's `#`s and the space after them, a fence or rule line's
  /// content, an image line's markdown. Never a terminator.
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
/// the line's text and the fence/table state the line starts in. The
/// queries answer for the text last passed to [update].
class LivePreviewModel {
  LivePreviewModel();

  /// Test-only work counter: each line whose result the model computes
  /// (rather than serving it from its cache) adds one. Never read by
  /// production code.
  static int debugLinesParsed = 0;

  /// Brings the model to [text]. Unchanged text parses nothing; an edit
  /// parses only the lines it changed, plus the lines whose fence or table
  /// state it changed. The result always equals a fresh model's.
  void update(String text) {}

  /// The text last passed to [update] (`''` before the first).
  String get text => '';

  /// Every line, in order, covering the whole text.
  List<PreviewLine> get lines => const [];

  /// Every line's tokens, in text order.
  List<PreviewToken> get tokens => const [];

  /// The tokens revealed for [selection] while [focused] (Req 7): a collapsed
  /// caret inside or at either end of the token's span, or a range selection
  /// that overlaps or touches it. None without focus or selection.
  List<PreviewToken> revealedTokens({
    SegmentSelection? selection,
    required bool focused,
  }) => const [];

  /// The indices of the lines whose line markup is revealed (Req 8): a
  /// heading, rule, image or transclusion line the selection touches; both
  /// fence lines of a block when it touches any line from the opening to the
  /// closing fence. None without focus or selection.
  Set<int> revealedLines({
    SegmentSelection? selection,
    required bool focused,
  }) => const {};

  /// The ranges drawn at zero width for [selection] and [focused]: sorted,
  /// disjoint, non-empty and inside [text].
  List<InlineRange> hiddenRanges({
    SegmentSelection? selection,
    required bool focused,
  }) => const [];

  /// The innermost token whose span holds the code unit at [offset]
  /// (`start <= offset < end`), or null.
  PreviewToken? tokenAt(int offset) => null;
}
