// WI #328 (Spec #327 R1-R9, TD1, TD2; ruling D1): the one pure-Dart table
// writer. Builds an inserted table, maps an offset to a table cell, applies
// every table action with its disabled rules, normalizes, and plans where an
// inserted table goes and where the caret lands. No Flutter imports.
// Offsets are UTF-16 code units into the text passed in.
//
// SKELETON (red mode): signatures only; every function returns a neutral
// value. The implementer replaces the bodies.

import 'attachment_insert.dart';
import 'markdown_table.dart';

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
  bool isEnabled(TableAction action) => false;
}

/// The table and cell at [offset] in [text] (R4), or null when [offset] is
/// not on a table line. [text] is a note body, a segment's text or the
/// mobile field's text.
///
/// The cell follows `tableOffsetTarget`'s rule (called, not re-implemented);
/// an offset in an empty cell, from just after its `| ` on, is in that cell
/// (so the caret R8 and R9 place maps back to the cell they name).
TableTarget? tableTargetAt(String text, int offset) => null;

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
}) => null;

/// [table] (a header line, a delimiter line and body lines with their
/// terminators, the last line's kept as given) in the normalized form of R6.
String normalizeTable(String table) => '';

/// The header names of the Headers field text [headers] (R2): null when it
/// holds no non-whitespace character; otherwise the comma-separated items,
/// each trimmed of spaces and tabs (an empty item is a blank name). The
/// names are returned as typed (unescaped).
List<String>? parseTableHeaders(String headers) => null;

/// The normalized text of a new table (R1-R3): one header line, one
/// delimiter line (`---` in every column) and [rows] blank body lines,
/// joined by `\n`, with no terminator after the last line. With [headers]
/// the header cells hold those names (an unescaped `|` written `\|`, R2) and
/// the column count is `headers.length`; otherwise [columns] blank header
/// cells.
String buildTable({
  required int columns,
  required int rows,
  List<String>? headers,
}) => '';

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
}) => const AttachmentInsertPlan(start: 0, end: 0, replacement: '', caret: 0);
