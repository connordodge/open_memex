// Pure-Dart mind map model: parse a map note's body into nodes with line
// spans, and give the body back byte for byte (Spec #349 R1-R13, TD5; rulings
// D1, D14; WI #355). No Flutter imports, no dart:ui.
//
// SKELETON (test(#355)): signatures and neutral stubs only.

/// The frontmatter `role` of a mind map note (R1).
const mindMapRole = '';

/// A node's task box (R11).
enum MindMapTask {
  /// No task box.
  none,

  /// `[ ] `.
  open,

  /// `[x] ` or `[X] `.
  done,
}

/// The kind of one [MindMapRun].
enum MindMapRunKind { plain, link }

/// One run of a node's text for drawing (R6): literal text, or a wikilink's
/// display text (its alias, else its title).
class MindMapRun {
  const MindMapRun({required this.kind, required this.text, this.target});

  final MindMapRunKind kind;

  /// The text shown.
  final String text;

  /// For a [MindMapRunKind.link] run, the wikilink's target title; null for
  /// a plain run.
  final String? target;
}

/// One node of the map: the central node (the note title) or a list item.
class MindMapNode {
  const MindMapNode({
    required this.text,
    this.displayRuns = const [],
    this.links = const [],
    this.task = MindMapTask.none,
    this.hasNote = false,
    this.noteLines = const [],
    this.children = const [],
    this.firstLine = -1,
    this.continuationLines = const [],
    this.subtreeEnd = -1,
    this.indent = 0,
    this.contentColumn = 0,
    this.marker = '',
    this.numberedRun,
    this.indexPath = const [],
    this.indexKey = '',
    this.textPath = const [],
  });

  /// The item's first line after the marker and any task box, as written,
  /// with no line terminator (R6). The title for the central node.
  final String text;

  /// [text] as plain and link runs (R6).
  final List<MindMapRun> displayRuns;

  /// The wikilink target titles in [text], in order.
  final List<String> links;

  final MindMapTask task;

  /// Whether the item has continuation lines (R8, the note marker).
  final bool hasNote;

  /// The continuation lines' text, without terminators, with the item's
  /// content-column indent removed.
  final List<String> noteLines;

  /// Child nodes in list order (R4). For the central node: the main
  /// branches.
  final List<MindMapNode> children;

  /// Index into [MindMapDocument.lines] of the item's first line; -1 for the
  /// central node.
  final int firstLine;

  /// Indexes into [MindMapDocument.lines] of the item's continuation lines
  /// (non-blank lines only), in order.
  final List<int> continuationLines;

  /// One past the last non-blank line of the item's subtree (the item, its
  /// continuation lines and every descendant's lines).
  final int subtreeEnd;

  /// Columns before the marker (a tab counts 4).
  final int indent;

  /// The CommonMark content column of the item, in columns.
  final int contentColumn;

  /// The marker as written: `-`, `*`, `+`, `09.`, `3)`.
  final String marker;

  /// For a numbered item, the [firstLine] of each item of the run of
  /// consecutive numbered siblings it belongs to, in order (itself
  /// included); null for a bullet item.
  final List<int>? numberedRun;

  /// `[]` for the central node, else the child indexes from the central
  /// node down.
  final List<int> indexPath;

  /// `c` for the central node, else [indexPath] joined with `.` (D14).
  final String indexKey;

  /// The node texts from the main branch down; `[]` for the central node
  /// (TD3).
  final List<String> textPath;
}

/// What a map body holds outside its lists (R10, L26): the data behind the
/// "Text" badge. The Note footer and an `## Auto-added links` section are
/// never counted.
class MindMapOffMap {
  const MindMapOffMap({
    this.paragraphs = 0,
    this.headings = 0,
    this.tables = 0,
    this.codeBlocks = 0,
    this.yamlBlocks = 0,
    this.offset,
  });

  final int paragraphs;
  final int headings;
  final int tables;
  final int codeBlocks;
  final int yamlBlocks;

  /// The UTF-16 offset into the body of the first counted line, or null
  /// when nothing is counted.
  final int? offset;

  /// Whether nothing is counted (no badge).
  bool get isEmpty => false;
}

/// A parsed mind map note (TD5).
class MindMapDocument {
  const MindMapDocument({
    required this.title,
    required this.central,
    this.nodes = const [],
    this.lines = const [],
    this.offMap = const MindMapOffMap(),
  });

  /// Parses [body] of the note titled [title].
  factory MindMapDocument.parse(String title, String body) =>
      const MindMapDocument(
        title: '',
        central: MindMapNode(text: ''),
      );

  final String title;

  /// The central node: [title], with the main branches as children.
  final MindMapNode central;

  /// Every list-item node in body order (the central node excluded).
  final List<MindMapNode> nodes;

  /// The body's lines, each with its line terminator exactly as written (the
  /// last may have none; a final terminator adds no empty line, and an
  /// empty body has no lines). `lines.join()` is the body.
  final List<String> lines;

  final MindMapOffMap offMap;

  /// The main branches in body order (R3).
  List<MindMapNode> get mainBranches => const [];

  /// The node whose [MindMapNode.textPath] is [path]; the first match when
  /// sibling texts repeat (R17); null when none.
  MindMapNode? nodeAtTextPath(List<String> path) => null;

  /// The body back; byte-identical to the parsed body (R13).
  String toBody() => '';
}
