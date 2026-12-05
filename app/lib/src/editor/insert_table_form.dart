// WI #328 (Spec #327 R2, R3, R15-R17, L18, L22): the Insert table dialog's
// form model, shared by the desktop and mobile dialogs (they only render
// it). Pure Dart, no Flutter imports.
//
// SKELETON (red mode): signatures only; every member returns a neutral
// value. The implementer replaces the bodies.

import 'attachment_insert.dart';

/// The preview grid's shape (L22): at most 8 columns and 6 body rows drawn;
/// beyond either, one extra trailing `…` column or row.
final class TablePreviewShape {
  const TablePreviewShape({
    required this.columns,
    required this.rows,
    required this.moreColumns,
    required this.moreRows,
    required this.headers,
  });

  /// Real columns drawn (1..8).
  final int columns;

  /// Real body rows drawn (1..6).
  final int rows;

  /// A trailing `…` column stands for the columns beyond [columns].
  final bool moreColumns;

  /// A trailing `…` row stands for the rows beyond [rows].
  final bool moreRows;

  /// The header band's names, one per drawn column (blank strings when the
  /// Headers field has no names).
  final List<String> headers;
}

/// The Insert table dialog's state (immutable; every change returns a new
/// form). Defaults: Columns 3, Rows 2, Headers empty.
final class InsertTableForm {
  const InsertTableForm();

  static const columnsRangeError = 'Enter a whole number from 1 to 20.';
  static const rowsRangeError = 'Enter a whole number from 1 to 100.';

  /// The form after the Columns field's text became [text] (digits only:
  /// any other character is dropped).
  InsertTableForm withColumnsText(String text) => this;

  /// The form after the Rows field's text became [text] (digits only).
  InsertTableForm withRowsText(String text) => this;

  /// The form after the Headers field's text became [text].
  InsertTableForm withHeadersText(String text) => this;

  /// The form after the Columns field lost focus.
  InsertTableForm blurColumns() => this;

  /// The form after the Rows field lost focus.
  InsertTableForm blurRows() => this;

  /// The form after a Columns stepper press (-1 or +1).
  InsertTableForm stepColumns(int delta) => this;

  /// The form after a Rows stepper press (-1 or +1).
  InsertTableForm stepRows(int delta) => this;

  /// The text the Columns field shows: the Headers item count while
  /// locked, else the last typed value.
  String get columnsText => '';

  /// The text the Rows field shows.
  String get rowsText => '';

  /// The Headers field's text.
  String get headersText => '';

  /// Whether Columns is locked by Headers (R16).
  bool get columnsLocked => false;

  /// The header names (R2), or null when Headers has no names.
  List<String>? get headerNames => null;

  /// The column count when valid (1..20), else null.
  int? get columns => null;

  /// The body row count when valid (1..100), else null.
  int? get rows => null;

  /// The Columns error line, or null (R17). Shown in place of the hint.
  String? get columnsError => null;

  /// The Rows error line, or null (R17). Shown in place of the hint.
  String? get rowsError => null;

  /// The Columns hint: `1 to 20`, or `Set by Headers` while locked.
  String get columnsHint => '';

  /// The Rows hint: `Plus a header row`.
  String get rowsHint => '';

  /// Whether the Columns − stepper is enabled (never while locked).
  bool get canDecrementColumns => false;

  /// Whether the Columns + stepper is enabled (never while locked).
  bool get canIncrementColumns => false;

  /// Whether the Rows − stepper is enabled.
  bool get canDecrementRows => false;

  /// Whether the Rows + stepper is enabled.
  bool get canIncrementRows => false;

  /// Whether Insert is enabled: every field valid.
  bool get canInsert => false;

  /// The preview grid's shape, or null while any field is invalid.
  TablePreviewShape? get preview => null;

  /// The no-preview box text while any field is invalid (Columns wins),
  /// else null.
  String? get noPreviewText => null;

  /// The caption under the preview (`3 columns × 2 rows, plus a header
  /// row`), or null while any field is invalid.
  String? get caption => null;

  /// The insert edit for [body] at [anchorLine] (as `planTableInsert` with
  /// this form's columns, rows and header names), or null when Insert is
  /// disabled.
  AttachmentInsertPlan? plan({
    required String body,
    required int? anchorLine,
    required bool daily,
  }) => null;
}
