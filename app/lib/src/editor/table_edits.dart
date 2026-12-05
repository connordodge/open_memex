// WI #328 (Spec #327 R1-R9, TD1, TD2; ruling D1): the one pure-Dart table
// writer. Builds an inserted table, maps an offset to a table cell, applies
// every table action with its disabled rules, normalizes, and plans where an
// inserted table goes and where the caret lands. No Flutter imports.
// Offsets are UTF-16 code units into the text passed in.

import 'dart:math' as math;
import 'dart:ui' show TextRange;

import 'package:characters/characters.dart';

import 'attachment_insert.dart';
import 'markdown_inline.dart';
import 'markdown_lines.dart';
import 'markdown_table.dart';
import 'table_geometry.dart';

/// A table cell address (R4): row 0 is the header row (the delimiter line
/// maps to row 0), body rows are 1..n; columns are 0..C-1 where C is the
/// header's cell count.
final class TableCellRef {
  const TableCellRef(this.row, this.column);

  final int row;
  final int column;

  @override
  bool operator ==(Object other) =>
      other is TableCellRef && other.row == row && other.column == column;

  @override
  int get hashCode => Object.hash(row, column);

  @override
  String toString() => 'TableCellRef($row, $column)';
}

/// The table actions (R5).
enum TableAction {
  addRowAbove,
  addRowBelow,
  deleteRow,
  addColumnLeft,
  addColumnRight,
  deleteColumn,
  alignLeft,
  alignCenter,
  alignRight,
}

/// The table holding an offset, and the cell the offset maps to (R4).
final class TableTarget {
  const TableTarget({
    required this.start,
    required this.end,
    required this.cell,
    required this.columnCount,
    required this.bodyRowCount,
    required this.alignment,
  });

  /// Offset of the table's header line's first code unit.
  final int start;

  /// Offset just past the table's last line's content (before its
  /// terminator).
  final int end;

  /// The cell the offset maps to (R4).
  final TableCellRef cell;

  /// The header's cell count, C.
  final int columnCount;

  /// The number of body rows (0 for a header-only table).
  final int bodyRowCount;

  /// The current alignment of [cell]'s column; a `---` column is
  /// [TableAlign.left] (R5).
  final TableAlign alignment;

  /// Whether [action] is enabled on [cell] (R5): Add Row Above and Delete
  /// Row are disabled on row 0; Delete Column is disabled with one column.
  bool isEnabled(TableAction action) => switch (action) {
    TableAction.addRowAbove || TableAction.deleteRow => cell.row != 0,
    TableAction.deleteColumn => columnCount > 1,
    _ => true,
  };
}

/// The table and cell at [offset] in [text] (R4), or null when [offset] is
/// not on a table line. [text] is a note body, a segment's text or the
/// mobile field's text.
///
/// The cell follows `tableOffsetTarget`'s rule (called, not re-implemented);
/// an offset in an empty cell, from just after its `| ` on, is in that cell
/// (so the caret R8 and R9 place maps back to the cell they name).
TableTarget? tableTargetAt(String text, int offset) {
  final source = _SourceTable.at(text, offset);
  if (source == null) return null;
  final cell = source.cellAt(offset).cell;
  return TableTarget(
    start: source.start,
    end: source.end,
    cell: cell,
    columnCount: source.columnCount,
    bodyRowCount: source.body.length,
    alignment: _tableAlign(source.model.aligns[cell.column]),
  );
}

/// One table edit: replace `[start, end)` of the text with [replacement],
/// then put the caret at [caret] (an offset into the edited text).
final class TableEdit {
  const TableEdit({
    required this.start,
    required this.end,
    required this.replacement,
    required this.caret,
    this.caretCell,
  });

  final int start;
  final int end;
  final String replacement;

  /// The caret offset in the edited text (R9).
  final int caret;

  /// The cell holding [caret] in the edited table, or null when the caret
  /// stays outside the table (R9).
  final TableCellRef? caretCell;
}

/// Applies [action] to the table holding offset [target] of [text], at the
/// cell [target] maps to (R4, R5), re-padding the whole table (R6).
/// [caret] is the editor's caret before the action (defaults to [target]);
/// the edit's caret follows R9.
///
/// Null ("no edit") when [target] is not on a table line, when [action] is
/// disabled on that cell, or when the result equals the current text.
TableEdit? applyTableAction(
  String text, {
  required int target,
  required TableAction action,
  int? caret,
}) {
  final source = _SourceTable.at(text, target);
  if (source == null) return null;
  final cell = source.cellAt(target).cell;
  final enabled = TableTarget(
    start: source.start,
    end: source.end,
    cell: cell,
    columnCount: source.columnCount,
    bodyRowCount: source.body.length,
    alignment: TableAlign.left,
  ).isEnabled(action);
  if (!enabled) return null;

  final at = caret ?? target;
  final before = source.contains(at) ? source.cellAt(at) : null;
  final model = source.model;
  final row = cell.row;
  final column = cell.column;
  // The caret's cell and its offset in that cell's text after the action;
  // null keeps a caret outside the table outside it.
  TableCellRef? caretCell = before?.cell;
  var within = before?.within ?? 0;
  switch (action) {
    case TableAction.addRowAbove:
      model.insertRow(row);
      caretCell = TableCellRef(row, column);
      within = 0;
    case TableAction.addRowBelow:
      model.insertRow(row + 1);
      caretCell = TableCellRef(row + 1, column);
      within = 0;
    case TableAction.addColumnLeft:
      model.insertColumn(column);
      caretCell = TableCellRef(0, column);
      within = 0;
    case TableAction.addColumnRight:
      model.insertColumn(column + 1);
      caretCell = TableCellRef(0, column + 1);
      within = 0;
    case TableAction.deleteRow:
      final bodyRows = model.rows.length - 1;
      model.deleteRow(row);
      if (caretCell != null) {
        if (caretCell.row == row) {
          // The row below moves up into [row]; the last row's caret goes up.
          caretCell = TableCellRef(
            row < bodyRows ? row : row - 1,
            caretCell.column,
          );
          within = 0;
        } else if (caretCell.row > row) {
          caretCell = TableCellRef(caretCell.row - 1, caretCell.column);
        }
      }
    case TableAction.deleteColumn:
      model.deleteColumn(column);
      if (caretCell != null) {
        if (caretCell.column == column) {
          // The column left of it, or the right one moving into column 0.
          caretCell = TableCellRef(caretCell.row, math.max(column - 1, 0));
          within = 0;
        } else if (caretCell.column > column) {
          caretCell = TableCellRef(caretCell.row, caretCell.column - 1);
        }
      }
    case TableAction.alignLeft:
      model.aligns[column] = _Align.left;
    case TableAction.alignCenter:
      model.aligns[column] = _Align.center;
    case TableAction.alignRight:
      model.aligns[column] = _Align.right;
  }

  final rendered = model.render();
  final replacement = rendered.text;
  if (replacement == text.substring(source.start, source.end)) return null;
  final int newCaret;
  if (caretCell == null) {
    newCaret = at < source.start
        ? at
        : at + replacement.length - (source.end - source.start);
  } else {
    final cellText = model.rows[caretCell.row][caretCell.column];
    newCaret =
        source.start +
        rendered.textStarts[caretCell.row][caretCell.column] +
        math.min(within, cellText.length);
  }
  return TableEdit(
    start: source.start,
    end: source.end,
    replacement: replacement,
    caret: newCaret,
    caretCell: caretCell,
  );
}

/// [table] (a header line, a delimiter line and body lines with their
/// terminators, the last line's kept as given) in the normalized form of R6.
String normalizeTable(String table) {
  final lines = classifyLines(table, atSegmentStart: false);
  if (lines.first.kind != MdLineKind.tableHeader) return table;
  final source = _SourceTable.fromLines(table, lines, 0);
  return source.model.render().text + table.substring(source.end);
}

/// The header names of the Headers field text [headers] (R2): null when it
/// holds no non-whitespace character; otherwise the comma-separated items,
/// each trimmed of spaces and tabs (an empty item is a blank name). The
/// names are returned as typed (unescaped).
List<String>? parseTableHeaders(String headers) {
  if (headers.trim().isEmpty) return null;
  return [for (final item in headers.split(',')) _trimSpaces(item)];
}

/// The normalized text of a new table (R1-R3): one header line, one
/// delimiter line (`---` in every column) and [rows] blank body lines,
/// joined by `\n`, with no terminator after the last line. With [headers]
/// the header cells hold those names (an unescaped `|` written `\|`, R2) and
/// the column count is `headers.length`; otherwise [columns] blank header
/// cells. The header line always splits into exactly that many cells: a
/// wikilink that names would form across a cell pipe has its `[[` written
/// `[\[` (R2).
String buildTable({
  required int columns,
  required int rows,
  List<String>? headers,
}) {
  final count = headers?.length ?? columns;
  final header = headers == null
      ? List<String>.filled(count, '')
      : _headerCells(headers);
  final model = _TableModel(
    indent: '',
    columnCount: count,
    rows: [
      header,
      for (var r = 0; r < rows; r++) List<String>.filled(count, ''),
    ],
    aligns: List<_Align>.filled(count, _Align.none),
    terminators: [for (var i = 0; i < rows + 1; i++) '\n', ''],
  );
  return model.render().text;
}

/// Where a new table goes in [body] and where the caret lands (R7, R8):
/// placement is [planAttachmentInsert]'s for the table's lines, at
/// [anchorLine] (null: no caret, the end of the person section); the caret
/// is at the start of the first header cell's text, or of the first body
/// cell's when [headers] is non-null.
AttachmentInsertPlan planTableInsert({
  required String body,
  required int? anchorLine,
  required bool daily,
  required int columns,
  required int rows,
  List<String>? headers,
}) {
  final table = buildTable(columns: columns, rows: rows, headers: headers);
  final lines = table.split('\n');
  final plan = planAttachmentInsert(
    body: body,
    anchorLine: anchorLine,
    lines: lines,
    daily: daily,
  );
  // The replacement is the table with only line breaks around it.
  final tableStart = plan.start + plan.replacement.indexOf(table);
  // Every line starts `| `; with names the caret skips the header and the
  // delimiter line (each with its `\n`).
  final lineOffset = headers == null
      ? 0
      : lines[0].length + 1 + lines[1].length + 1;
  return AttachmentInsertPlan(
    start: plan.start,
    end: plan.end,
    replacement: plan.replacement,
    caret: tableStart + lineOffset + 2,
  );
}

// ---------------------------------------------------------------------------
// Internals.

/// A column's delimiter: `---` (none), `:---`, `:---:` or `---:`.
enum _Align { none, left, center, right }

TableAlign _tableAlign(_Align align) => switch (align) {
  _Align.center => TableAlign.center,
  _Align.right => TableAlign.right,
  _ => TableAlign.left,
};

/// The alignment a delimiter cell's text [cell] writes (a valid delimiter).
_Align _alignOf(String cell) {
  final left = cell.startsWith(':');
  final right = cell.endsWith(':');
  if (left && right) return _Align.center;
  if (right) return _Align.right;
  if (left) return _Align.left;
  return _Align.none;
}

/// The narrowest column a delimiter allows: 3 dashes plus its colons.
int _delimiterWidth(_Align align) => switch (align) {
  _Align.none => 3,
  _Align.left || _Align.right => 4,
  _Align.center => 5,
};

/// The delimiter cell for [align] stretched with dashes to [width].
String _delimiter(_Align align, int width) => switch (align) {
  _Align.none => '-' * width,
  _Align.left => ':${'-' * (width - 1)}',
  _Align.right => '${'-' * (width - 1)}:',
  _Align.center => ':${'-' * (width - 2)}:',
};

/// [text]'s width in user-perceived characters (grapheme clusters, R6).
int _width(String text) => text.characters.length;

/// [text] without leading and trailing spaces and tabs.
String _trimSpaces(String text) {
  var from = 0;
  var to = text.length;
  bool space(int unit) => unit == 0x20 || unit == 0x09;
  while (from < to && space(text.codeUnitAt(from))) {
    from++;
  }
  while (to > from && space(text.codeUnitAt(to - 1))) {
    to--;
  }
  return text.substring(from, to);
}

/// The header cell texts for [headers] (R2): each name's cell-splitting `|`
/// written `\|`; then, judged on the joined header line, a wikilink that
/// spans a cell pipe has its opening `[[` written `[\[`, and any other pipe
/// that would still split inside a name is written `\|`, until the line
/// splits into exactly `headers.length` cells. Padding adds only spaces
/// after cell text, which never changes either decision.
List<String> _headerCells(List<String> headers) {
  final names = [for (final name in headers) _escapePipes(name)];
  while (true) {
    final starts = <int>[];
    final line = StringBuffer('| ');
    for (var i = 0; i < names.length; i++) {
      if (i > 0) line.write(' | ');
      starts.add(line.length);
      line.write(names[i]);
    }
    line.write(' |');
    final text = line.toString();
    final separators = {for (final start in starts.skip(1)) start - 2};
    // The name holding header-line offset [at], and [at] within it.
    (int, int) nameAt(int at) {
      final i = starts.lastIndexWhere((start) => start <= at);
      return (i, at - starts[i]);
    }

    final crossing = tokenizeInline(text)
        .where((token) => token.kind == InlineTokenKind.wikilink)
        .map((token) => token.span)
        .where(
          (span) =>
              separators.any((pipe) => span.start < pipe && pipe < span.end),
        )
        .firstOrNull;
    if (crossing != null) {
      final (i, at) = nameAt(crossing.start);
      names[i] = names[i].replaceRange(at + 1, at + 1, r'\');
      continue;
    }
    final stray = splitTableLine(text).pipes
        .where((pipe) => pipe > 0 && pipe < text.length - 1)
        .where((pipe) => !separators.contains(pipe))
        .firstOrNull;
    if (stray != null) {
      final (i, at) = nameAt(stray);
      names[i] = names[i].replaceRange(at, at, r'\');
      continue;
    }
    return names;
  }
}

/// [name] with every cell-splitting `|` (not already escaped, not inside a
/// wikilink, as [splitTableLine] decides) written `\|` (R2).
String _escapePipes(String name) {
  final pipes = splitTableLine(name).pipes;
  var out = name;
  for (final pipe in pipes.reversed) {
    out = out.replaceRange(pipe, pipe, r'\');
  }
  return out;
}

/// A table's content: rows of cell texts (row 0 the header, then the body
/// rows), each at least [columnCount] long (short rows padded with blank
/// cells, cells beyond the header's count kept after them), the column
/// alignments, and the terminator after each line (header, delimiter, body
/// lines; the last line's is `''`, it stays outside the table's range).
final class _TableModel {
  _TableModel({
    required this.indent,
    required this.columnCount,
    required this.rows,
    required this.aligns,
    required this.terminators,
  });

  final String indent;
  int columnCount;
  final List<List<String>> rows;
  final List<_Align> aligns;
  final List<String> terminators;

  /// The table's first terminator, which a new row takes (R6).
  String get _first => terminators.first;

  /// Inserts a blank row so it becomes row [row] (1..n+1).
  void insertRow(int row) {
    rows.insert(row, List<String>.filled(columnCount, ''));
    final line = row + 1;
    if (line == terminators.length) {
      terminators[line - 1] = _first;
      terminators.add('');
    } else {
      terminators.insert(line, _first);
    }
  }

  /// Removes body row [row] (1..n).
  void deleteRow(int row) {
    rows.removeAt(row);
    final line = row + 1;
    if (line == terminators.length - 1) {
      terminators.removeLast();
      terminators[terminators.length - 1] = '';
    } else {
      terminators.removeAt(line);
    }
  }

  /// Inserts a blank, unaligned column so it becomes column [column].
  void insertColumn(int column) {
    for (final row in rows) {
      row.insert(column, '');
    }
    aligns.insert(column, _Align.none);
    columnCount++;
  }

  /// Removes column [column] from every row.
  void deleteColumn(int column) {
    for (final row in rows) {
      row.removeAt(column);
    }
    aligns.removeAt(column);
    columnCount--;
  }

  /// The normalized text (R6), from the header line's first code unit to
  /// the last line's content end, and each cell's text start in it.
  ({String text, List<List<int>> textStarts}) render() {
    final widths = [
      for (var c = 0; c < columnCount; c++)
        rows.fold(
          _delimiterWidth(aligns[c]),
          (width, row) => math.max(width, _width(row[c])),
        ),
    ];
    final out = StringBuffer();
    final textStarts = <List<int>>[];
    void line(List<String> cells, {List<int>? starts}) {
      out
        ..write(indent)
        ..write('|');
      for (var c = 0; c < cells.length; c++) {
        starts?.add(out.length + 1);
        final cell = cells[c];
        final pad = c < columnCount ? widths[c] - _width(cell) : 0;
        out.write(' $cell${' ' * pad} |');
      }
    }

    for (var r = 0; r < rows.length; r++) {
      final starts = <int>[];
      line(rows[r], starts: starts);
      textStarts.add(starts);
      out.write(terminators[r == 0 ? 0 : r + 1]);
      if (r == 0) {
        line([
          for (var c = 0; c < columnCount; c++)
            _delimiter(aligns[c], widths[c]),
        ]);
        out.write(terminators[1]);
      }
    }
    return (text: out.toString(), textStarts: textStarts);
  }
}

/// The cell an offset maps to (R4), and the offset's place in that cell's
/// text (clamped to it; a delimiter offset clamped to the header cell's).
typedef _CellPlace = ({TableCellRef cell, int within});

/// A table as it stands in a text: its split lines and its range.
final class _SourceTable {
  _SourceTable._(this.text, this.header, this.delimiter, this.body, this.terms);

  /// The table holding the line of [offset] in [text], or null.
  static _SourceTable? at(String text, int offset) {
    if (offset < 0 || offset > text.length) return null;
    final lines = classifyLines(text, atSegmentStart: true);
    var i = 0;
    while (i + 1 < lines.length && lines[i + 1].start <= offset) {
      i++;
    }
    if (!_isTableLine(lines[i].kind)) return null;
    while (lines[i].kind != MdLineKind.tableHeader) {
      i--;
    }
    return _SourceTable.fromLines(text, lines, i);
  }

  /// The table whose header line is [lines]`[header]`.
  static _SourceTable fromLines(String text, List<MdLine> lines, int header) {
    TableLine split(MdLine line) =>
        splitTableLine(text, start: line.start, end: line.contentEnd);
    var last = header + 1;
    while (last + 1 < lines.length &&
        lines[last + 1].kind == MdLineKind.tableBody) {
      last++;
    }
    return _SourceTable._(
      text,
      split(lines[header]),
      split(lines[header + 1]),
      [for (var i = header + 2; i <= last; i++) split(lines[i])],
      [for (var i = header; i < last; i++) lines[i].terminator, ''],
    );
  }

  static bool _isTableLine(MdLineKind kind) => const {
    MdLineKind.tableHeader,
    MdLineKind.tableDelimiter,
    MdLineKind.tableBody,
  }.contains(kind);

  final String text;
  final TableLine header;
  final TableLine delimiter;
  final List<TableLine> body;
  final List<String> terms;

  int get start => header.start;
  int get end => body.isEmpty ? delimiter.end : body.last.end;
  int get columnCount => header.cells.length;

  /// Whether [offset] is on one of the table's lines (its last line's
  /// terminator included).
  bool contains(int offset) =>
      offset >= start &&
      (offset <= end || (offset == end + 1 && text.startsWith('\r\n', end)));

  /// The table's content model (R6): trimmed cell texts, short rows padded.
  _TableModel get model {
    List<String> cells(TableLine line) => [
      for (final cell in line.cells) cell.text(text),
      for (var c = line.cells.length; c < columnCount; c++) '',
    ];
    var indent = 0;
    while (indent < 3 &&
        start + indent < header.end &&
        text.codeUnitAt(start + indent) == 0x20) {
      indent++;
    }
    return _TableModel(
      indent: ' ' * indent,
      columnCount: columnCount,
      rows: [cells(header), for (final line in body) cells(line)],
      aligns: [for (final cell in delimiter.cells) _alignOf(cell.text(text))],
      terminators: [...terms],
    );
  }

  /// The cell [offset] (on a table line) maps to, by `tableOffsetTarget`'s
  /// rule (R4), with an empty cell starting just after its `| `.
  _CellPlace cellAt(int offset) {
    final rows = [header, ...body];
    final target = tableOffsetTarget(
      offset,
      rowLines: [for (final line in rows) _range(line)],
      delimiterLine: _range(delimiter),
      rowCells: [for (final line in rows) _cellStarts(line)],
      headerCount: columnCount,
    );
    if (target.headerBand) {
      // The delimiter line by the same rule, as the only row (no band).
      final column = tableOffsetTarget(
        offset,
        rowLines: [_range(delimiter)],
        delimiterLine: TextRange.collapsed(delimiter.end + 1),
        rowCells: [_cellStarts(delimiter)],
        headerCount: columnCount,
      ).column;
      // Delimiter offsets say nothing about the header text's characters,
      // so the caret counts as at the header cell's text start (R9).
      return (cell: TableCellRef(0, column), within: 0);
    }
    final line = rows[target.row];
    final within = target.column < line.cells.length
        ? (offset - line.cells[target.column].start).clamp(
            0,
            line.cells[target.column].end - line.cells[target.column].start,
          )
        : 0;
    return (cell: TableCellRef(target.row, target.column), within: within);
  }

  static TextRange _range(TableLine line) =>
      TextRange(start: line.start, end: line.end);

  /// [line]'s cells as ranges, an empty cell starting just after the `| `
  /// before it (R8, R9 put the caret there).
  static List<TextRange> _cellStarts(TableLine line) => [
    for (final cell in line.cells)
      TextRange(start: _emptyCellStart(line, cell), end: cell.end),
  ];

  static int _emptyCellStart(TableLine line, TableCell cell) {
    if (cell.start != cell.end) return cell.start;
    final before = line.pipes.lastWhere(
      (pipe) => pipe < cell.start,
      orElse: () => cell.start,
    );
    return math.min(before + 2, cell.start);
  }
}
