// Pure-Dart mind map model: parse a map note's body into nodes with line
// spans, and give the body back byte for byte (Spec #349 R1-R13, TD5; rulings
// D1, D14; WI #355). No Flutter imports, no dart:ui.
//
// Line kinds come from the editor's `classifyLines` and wikilinks from its
// inline tokenizer (D1: reuse, never fork). The Note footer is located with
// the editor's segment split, through `auto_added_links.dart`.

import 'dart:math' show max;

import '../editor/auto_added_links.dart';
import '../editor/markdown_inline.dart' show WikilinkToken, tokenizeInline;
import '../editor/markdown_lines.dart';

/// The frontmatter `role` of a mind map note (R1).
const mindMapRole = 'mind-map';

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

  @override
  String toString() => 'MindMapRun(${kind.name}, $text, $target)';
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
    this.noteText = '',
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

  /// [text] as plain and link runs (R6). The central node's title is one
  /// plain run.
  final List<MindMapRun> displayRuns;

  /// The wikilink target titles in [text], in order.
  final List<String> links;

  final MindMapTask task;

  /// Whether the item has continuation lines (R8, the note marker).
  final bool hasNote;

  /// The continuation lines' text, without terminators, with the item's
  /// content-column indent removed.
  final List<String> noteLines;

  /// The note as Markdown, for Turn into note (R46): [noteLines] joined
  /// with `\n`, plus an empty line for each blank line between two
  /// continuation lines (a blank line inside a continuation fence
  /// included). Where a child's lines sit between two continuation lines,
  /// one empty line stands for them, so the two parts stay separate
  /// paragraphs. Never starts or ends with a blank line; `''` without a
  /// note.
  final String noteText;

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
  /// continuation lines and every descendant's lines); -1 for the central
  /// node.
  final int subtreeEnd;

  /// Columns before the marker (a tab counts 4).
  final int indent;

  /// The CommonMark content column of the item, in columns.
  final int contentColumn;

  /// The marker as written: `-`, `*`, `+`, `09.`, `3)`.
  final String marker;

  /// For a numbered item, the [firstLine] of each item of the run of
  /// consecutive numbered siblings it belongs to, in order (itself
  /// included); null for a bullet item. A bullet sibling, a change between
  /// `.` and `)`, or a separate list breaks the run.
  final List<int>? numberedRun;

  /// `[]` for the central node, else the child indexes from the central
  /// node down.
  final List<int> indexPath;

  /// `c` for the central node, else [indexPath] joined with `.` (D14).
  final String indexKey;

  /// The node texts from the main branch down; `[]` for the central node
  /// (TD3).
  final List<String> textPath;

  @override
  String toString() => 'MindMapNode($indexKey, $text)';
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

  /// Blocks of consecutive non-blank prose lines outside lists (quote and
  /// rule lines included).
  final int paragraphs;

  /// Heading lines outside lists, each counted.
  final int headings;
  final int tables;
  final int codeBlocks;
  final int yamlBlocks;

  /// The UTF-16 offset into the body of the first counted line, or null
  /// when nothing is counted.
  final int? offset;

  /// Whether nothing is counted (no badge).
  bool get isEmpty =>
      paragraphs + headings + tables + codeBlocks + yamlBlocks == 0;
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
      _Parser(title, body).run();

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
  List<MindMapNode> get mainBranches => central.children;

  /// The node whose [MindMapNode.textPath] is [path]; the first match when
  /// sibling texts repeat (R17); null when none.
  MindMapNode? nodeAtTextPath(List<String> path) {
    var node = central;
    for (final text in path) {
      MindMapNode? next;
      for (final child in node.children) {
        if (child.text == text) {
          next = child;
          break;
        }
      }
      if (next == null) return null;
      node = next;
    }
    return node;
  }

  /// The body back; byte-identical to the parsed body (R13).
  String toBody() => lines.join();
}

/// A list item while the tree is built.
class _Item {
  _Item({
    required this.firstLine,
    required this.indent,
    required this.contentColumn,
    required this.marker,
    required this.text,
    required this.task,
    required this.list,
  });

  final int firstLine;
  final int indent;
  final int contentColumn;
  final String marker;
  final String text;
  final MindMapTask task;

  /// Which list (a run of lines no off-map block interrupts) the item is in.
  final int list;

  final List<int> continuation = [];
  final List<String> noteLines = [];

  /// [noteLines] with the blank-line gaps kept (see [MindMapNode.noteText]).
  final List<String> noteBody = [];
  final List<_Item> children = [];

  bool get isNumbered => !_bullets.contains(marker);

  /// `.` or `)` for a numbered item.
  String get delimiter => marker.substring(marker.length - 1);
}

const _bullets = {'-', '*', '+'};
const _space = 0x20;
const _tab = 0x09;

/// An item line's marker, content column, text and task box.
typedef _ItemLine = ({
  String marker,
  int contentColumn,
  String text,
  MindMapTask task,
});

class _Parser {
  _Parser(this.title, this.body);

  final String title;
  final String body;

  final _root = <_Item>[];
  final _stack = <_Item>[];
  var _list = 0;
  // Whether an item has been added since the last list ended. The stack
  // alone can't tell: an off-map line pops every item before the list ends.
  var _listOpen = false;

  // Off-map counts (R10).
  var _paragraphs = 0;
  var _headings = 0;
  var _tables = 0;
  var _codeBlocks = 0;
  var _yamlBlocks = 0;
  int? _offset;

  // Whether each md line is blank (whitespace only), fence lines included.
  var _blank = const <bool>[];

  MindMapDocument run() {
    final lines = _splitLines(body);
    final mapText = splitNoteFooter(body).body;
    final md = classifyLines(mapText, atSegmentStart: true);
    // A final terminator (or an empty text) leaves an empty last line.
    if (md.last.start == mapText.length) md.removeLast();

    _blank = [
      for (final line in md)
        mapText.substring(line.start, line.contentEnd).trim().isEmpty,
    ];

    final contents = [
      for (final line in md)
        switch (line.kind) {
          MdLineKind.fenceOpen ||
          MdLineKind.fenceInside ||
          MdLineKind.fenceClose ||
          MdLineKind.frontmatter => '',
          _ => mapText.substring(line.start, line.contentEnd),
        },
    ];
    final sectionStart = autoAddedLinksStart(contents);
    final sectionEnd = sectionStart < 0
        ? -1
        : autoAddedLinksEnd(contents, sectionStart);

    // Whether the line above is an item's first line or continuation line.
    var underItem = false;
    var afterBlank = false;
    var inParagraph = false;
    // The item a fence that opened as a continuation line belongs to.
    _Item? fenceOwner;

    for (var i = 0; i < md.length; i++) {
      final line = md[i];
      final content = mapText.substring(line.start, line.contentEnd);
      final kind = line.kind;

      if (i >= sectionStart && i < sectionEnd) {
        _endList();
        underItem = false;
        inParagraph = false;
        continue;
      }
      if (fenceOwner != null &&
          (kind == MdLineKind.fenceInside || kind == MdLineKind.fenceClose)) {
        _continue(fenceOwner, i, content);
        if (kind == MdLineKind.fenceClose) fenceOwner = null;
        underItem = true;
        afterBlank = false;
        continue;
      }
      fenceOwner = null;
      if (kind == MdLineKind.blank) {
        underItem = false;
        afterBlank = true;
        inParagraph = false;
        continue;
      }

      final item = _itemLine(line, content);
      if (item != null) {
        _addItem(i, line.indent, item);
        underItem = true;
        afterBlank = false;
        inParagraph = false;
        continue;
      }

      if (kind != MdLineKind.frontmatter &&
          kind != MdLineKind.fenceInside &&
          kind != MdLineKind.fenceClose &&
          _stack.isNotEmpty) {
        _Item? owner;
        if (!afterBlank && underItem && kind == MdLineKind.plain) {
          // Lazy continuation (R8).
          owner = _stack.last;
        } else {
          while (_stack.isNotEmpty && _stack.last.contentColumn > line.indent) {
            _stack.removeLast();
          }
          if (_stack.isNotEmpty) owner = _stack.last;
        }
        if (owner != null) {
          _continue(owner, i, content);
          if (kind == MdLineKind.fenceOpen) fenceOwner = owner;
          underItem = true;
          afterBlank = false;
          continue;
        }
      }

      // Off the map: the list (if any) ends here.
      _endList();
      underItem = false;
      afterBlank = false;
      switch (kind) {
        case MdLineKind.frontmatter:
          if (i == 0) _count(() => _yamlBlocks++, line.start);
          inParagraph = false;
        case MdLineKind.heading:
          _count(() => _headings++, line.start);
          inParagraph = false;
        case MdLineKind.fenceOpen:
          _count(() => _codeBlocks++, line.start);
          inParagraph = false;
        case MdLineKind.tableHeader:
          _count(() => _tables++, line.start);
          inParagraph = false;
        case MdLineKind.fenceInside ||
            MdLineKind.fenceClose ||
            MdLineKind.tableDelimiter ||
            MdLineKind.tableBody:
          inParagraph = false;
        default:
          if (!inParagraph) _count(() => _paragraphs++, line.start);
          inParagraph = true;
      }
    }

    final mainBranches = _build(_root, const [], const []);
    final nodes = <MindMapNode>[];
    void walk(List<MindMapNode> level) {
      for (final node in level) {
        nodes.add(node);
        walk(node.children);
      }
    }

    walk(mainBranches);
    return MindMapDocument(
      title: title,
      central: MindMapNode(
        text: title,
        displayRuns: [MindMapRun(kind: MindMapRunKind.plain, text: title)],
        children: mainBranches,
        indexKey: 'c',
      ),
      nodes: nodes,
      lines: lines,
      offMap: MindMapOffMap(
        paragraphs: _paragraphs,
        headings: _headings,
        tables: _tables,
        codeBlocks: _codeBlocks,
        yamlBlocks: _yamlBlocks,
        offset: _offset,
      ),
    );
  }

  void _count(void Function() increment, int start) {
    increment();
    _offset ??= start;
  }

  void _endList() {
    _stack.clear();
    if (!_listOpen) return;
    _listOpen = false;
    _list++;
  }

  void _addItem(int i, int indent, _ItemLine line) {
    while (_stack.isNotEmpty && _stack.last.contentColumn > indent) {
      _stack.removeLast();
    }
    final item = _Item(
      firstLine: i,
      indent: indent,
      contentColumn: line.contentColumn,
      marker: line.marker,
      text: line.text,
      task: line.task,
      list: _list,
    );
    (_stack.isEmpty ? _root : _stack.last.children).add(item);
    _stack.add(item);
    _listOpen = true;
  }

  void _continue(_Item owner, int i, String content) {
    if (content.trim().isEmpty) return;
    if (owner.continuation.isNotEmpty) {
      final gap = [
        for (var j = owner.continuation.last + 1; j < i; j++) _blank[j],
      ];
      if (gap.contains(false)) {
        owner.noteBody.add('');
      } else {
        owner.noteBody.addAll(gap.map((_) => ''));
      }
    }
    final text = _stripColumns(content, owner.contentColumn);
    owner.continuation.add(i);
    owner.noteLines.add(text);
    owner.noteBody.add(text);
  }

  List<MindMapNode> _build(
    List<_Item> items,
    List<int> indexPath,
    List<String> textPath,
  ) {
    final runs = _numberedRuns(items);
    return [
      for (var k = 0; k < items.length; k++)
        _node(
          items[k],
          runs[k],
          [...indexPath, k],
          [...textPath, items[k].text],
        ),
    ];
  }

  MindMapNode _node(
    _Item item,
    List<int>? run,
    List<int> indexPath,
    List<String> textPath,
  ) {
    final children = _build(item.children, indexPath, textPath);
    var last = item.firstLine;
    if (item.continuation.isNotEmpty) {
      last = max(last, item.continuation.last);
    }
    if (children.isNotEmpty) last = max(last, children.last.subtreeEnd - 1);
    final (runs, links) = _displayRuns(item.text);
    return MindMapNode(
      text: item.text,
      displayRuns: runs,
      links: links,
      task: item.task,
      hasNote: item.continuation.isNotEmpty,
      noteLines: List.unmodifiable(item.noteLines),
      noteText: item.noteBody.join('\n'),
      children: children,
      firstLine: item.firstLine,
      continuationLines: List.unmodifiable(item.continuation),
      subtreeEnd: last + 1,
      indent: item.indent,
      contentColumn: item.contentColumn,
      marker: item.marker,
      numberedRun: run,
      indexPath: indexPath,
      indexKey: indexPath.join('.'),
      textPath: textPath,
    );
  }
}

/// For each of [siblings], the first lines of its numbered run, or null.
List<List<int>?> _numberedRuns(List<_Item> siblings) {
  final out = List<List<int>?>.filled(siblings.length, null);
  var k = 0;
  while (k < siblings.length) {
    final first = siblings[k];
    if (!first.isNumbered) {
      k++;
      continue;
    }
    var end = k + 1;
    while (end < siblings.length &&
        siblings[end].isNumbered &&
        siblings[end].delimiter == first.delimiter &&
        siblings[end].list == first.list) {
      end++;
    }
    final run = List<int>.unmodifiable([
      for (var j = k; j < end; j++) siblings[j].firstLine,
    ]);
    for (var j = k; j < end; j++) {
      out[j] = run;
    }
    k = end;
  }
  return out;
}

/// [body] split after each `\n`, terminators kept; no empty last line.
List<String> _splitLines(String body) {
  final lines = <String>[];
  var start = 0;
  while (start < body.length) {
    final newline = body.indexOf('\n', start);
    final end = newline < 0 ? body.length : newline + 1;
    lines.add(body.substring(start, end));
    start = end;
  }
  return lines;
}

/// The item [line] opens (`-`, `*`, `+`, `1.` or `1)`, R5), or null.
_ItemLine? _itemLine(MdLine line, String content) {
  final at = _indentLength(content);
  int markerEnd;
  switch (line.kind) {
    case MdLineKind.bullet || MdLineKind.task:
      markerEnd = at + 1;
    case MdLineKind.numbered:
      markerEnd = at + line.number!.length + 1;
    case MdLineKind.plain:
      // `classifyLines` has no `1)` item (D1): recognise it here.
      var digits = 0;
      while (at + digits < content.length && _isDigit(content, at + digits)) {
        digits++;
      }
      final paren = at + digits;
      if (digits < 1 ||
          digits > 9 ||
          paren + 1 >= content.length ||
          content.codeUnitAt(paren) != 0x29 /* ) */ ||
          content.codeUnitAt(paren + 1) != _space) {
        return null;
      }
      markerEnd = paren + 1;
    default:
      return null;
  }
  final marker = content.substring(at, markerEnd);
  var spaces = 0;
  while (markerEnd + spaces < content.length &&
      content.codeUnitAt(markerEnd + spaces) == _space) {
    spaces++;
  }
  // CommonMark: 1-4 spaces after the marker set the content column; with
  // more, or with no text, the content column is one past the marker.
  final textStart = markerEnd + spaces;
  final gap = textStart == content.length || spaces > 4 ? 1 : spaces;
  var text = content.substring(markerEnd + gap);
  var task = MindMapTask.none;
  if (text.length >= 3 && (text.length == 3 || text.codeUnitAt(3) == _space)) {
    final box = text.substring(0, 3);
    if (box == '[ ]') task = MindMapTask.open;
    if (box == '[x]' || box == '[X]') task = MindMapTask.done;
    if (task != MindMapTask.none) {
      text = text.length == 3 ? '' : text.substring(4);
    }
  }
  return (
    marker: marker,
    contentColumn: line.indent + marker.length + gap,
    text: text,
    task: task,
  );
}

bool _isDigit(String s, int i) {
  final c = s.codeUnitAt(i);
  return c >= 0x30 && c <= 0x39;
}

/// The code units of [content]'s leading spaces and tabs.
int _indentLength(String content) {
  var i = 0;
  while (i < content.length &&
      (content.codeUnitAt(i) == _space || content.codeUnitAt(i) == _tab)) {
    i++;
  }
  return i;
}

/// [content] with up to [columns] columns of leading whitespace removed (a
/// tab counts 4; a tab that crosses [columns] leaves its extra columns as
/// spaces).
String _stripColumns(String content, int columns) {
  var removed = 0;
  var i = 0;
  while (i < content.length && removed < columns) {
    final c = content.codeUnitAt(i);
    if (c == _space) {
      removed += 1;
    } else if (c == _tab) {
      removed += 4;
    } else {
      break;
    }
    i++;
  }
  return '${' ' * max(0, removed - columns)}${content.substring(i)}';
}

/// [text] as plain and link runs, and its wikilink targets (R6).
(List<MindMapRun>, List<String>) _displayRuns(String text) {
  final runs = <MindMapRun>[];
  final links = <String>[];
  var at = 0;
  for (final token in tokenizeInline(text)) {
    if (token is! WikilinkToken || token.start < at) continue;
    if (token.start > at) {
      runs.add(
        MindMapRun(
          kind: MindMapRunKind.plain,
          text: text.substring(at, token.start),
        ),
      );
    }
    runs.add(
      MindMapRun(
        kind: MindMapRunKind.link,
        text: token.content.of(text),
        target: token.target,
      ),
    );
    links.add(token.target);
    at = token.end;
  }
  if (at < text.length) {
    runs.add(MindMapRun(kind: MindMapRunKind.plain, text: text.substring(at)));
  }
  return (List.unmodifiable(runs), List.unmodifiable(links));
}
