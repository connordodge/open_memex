// WI #328 (Spec #327 R2, R3, R15-R17, L18, L22): the Insert table dialog's
// form model, shared by the desktop and mobile dialogs (they only render
// it). Pure Dart, no Flutter imports.

import 'dart:math' as math;

import 'attachment_insert.dart';
import 'table_edits.dart';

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
  const InsertTableForm() : this._('3', '2', '', false, false);

  const InsertTableForm._(
    this._columnsTyped,
    this.rowsText,
    this.headersText,
    this._columnsBlurred,
    this._rowsBlurred,
  );

  static const columnsRangeError = 'Enter a whole number from 1 to 20.';
  static const rowsRangeError = 'Enter a whole number from 1 to 100.';

  static const _maxColumns = 20;
  static const _maxRows = 100;
  static const _previewColumns = 8;
  static const _previewRows = 6;

  /// The last Columns text typed (kept while Headers locks Columns).
  final String _columnsTyped;

  /// Whether the Columns field lost focus since its text last changed.
  final bool _columnsBlurred;

  /// Whether the Rows field lost focus since its text last changed.
  final bool _rowsBlurred;

  /// The text the Rows field shows.
  final String rowsText;

  /// The Headers field's text.
  final String headersText;

  InsertTableForm _copy({
    String? columnsTyped,
    String? rowsText,
    String? headersText,
    bool? columnsBlurred,
    bool? rowsBlurred,
  }) => InsertTableForm._(
    columnsTyped ?? _columnsTyped,
    rowsText ?? this.rowsText,
    headersText ?? this.headersText,
    columnsBlurred ?? _columnsBlurred,
    rowsBlurred ?? _rowsBlurred,
  );

  /// The form after the Columns field's text became [text] (digits only:
  /// any other character is dropped).
  InsertTableForm withColumnsText(String text) =>
      _copy(columnsTyped: _digits(text), columnsBlurred: false);

  /// The form after the Rows field's text became [text] (digits only).
  InsertTableForm withRowsText(String text) =>
      _copy(rowsText: _digits(text), rowsBlurred: false);

  /// The form after the Headers field's text became [text].
  InsertTableForm withHeadersText(String text) => _copy(headersText: text);

  /// The form after the Columns field lost focus.
  InsertTableForm blurColumns() => _copy(columnsBlurred: true);

  /// The form after the Rows field lost focus.
  InsertTableForm blurRows() => _copy(rowsBlurred: true);

  /// The form after a Columns stepper press (-1 or +1). Only an enabled
  /// stepper moves the value.
  InsertTableForm stepColumns(int delta) {
    final value = columns;
    if (value == null || !_canStepColumns(delta)) return this;
    return withColumnsText('${value + delta}');
  }

  /// The form after a Rows stepper press (-1 or +1). Only an enabled
  /// stepper moves the value.
  InsertTableForm stepRows(int delta) {
    final value = rows;
    if (value == null || !_canStepRows(delta)) return this;
    return withRowsText('${value + delta}');
  }

  /// The text the Columns field shows: the Headers item count while
  /// locked, else the last typed value.
  String get columnsText {
    final names = headerNames;
    return names == null ? _columnsTyped : '${names.length}';
  }

  /// Whether Columns is locked by Headers (R16).
  bool get columnsLocked => headerNames != null;

  /// The header names (R2), or null when Headers has no names.
  List<String>? get headerNames => parseTableHeaders(headersText);

  /// The column count when valid (1..20), else null.
  int? get columns => _inRange(columnsText, _maxColumns);

  /// The body row count when valid (1..100), else null.
  int? get rows => _inRange(rowsText, _maxRows);

  /// The Columns error line, or null (R17). Shown in place of the hint.
  String? get columnsError =>
      _error(columnsText, columns, _columnsBlurred) ? columnsRangeError : null;

  /// The Rows error line, or null (R17). Shown in place of the hint.
  String? get rowsError =>
      _error(rowsText, rows, _rowsBlurred) ? rowsRangeError : null;

  /// The Columns hint: `1 to 20`, or `Set by Headers` while locked.
  String get columnsHint => columnsLocked ? 'Set by Headers' : '1 to 20';

  /// The Rows hint: `Plus a header row`.
  String get rowsHint => 'Plus a header row';

  /// Whether the Columns − stepper is enabled (never while locked).
  bool get canDecrementColumns => _canStepColumns(-1);

  /// Whether the Columns + stepper is enabled (never while locked).
  bool get canIncrementColumns => _canStepColumns(1);

  /// Whether the Rows − stepper is enabled.
  bool get canDecrementRows => _canStepRows(-1);

  /// Whether the Rows + stepper is enabled.
  bool get canIncrementRows => _canStepRows(1);

  /// Whether Insert is enabled: every field valid.
  bool get canInsert => columns != null && rows != null;

  /// The preview grid's shape, or null while any field is invalid.
  TablePreviewShape? get preview {
    final c = columns;
    final r = rows;
    if (c == null || r == null) return null;
    final drawn = math.min(c, _previewColumns);
    final names = headerNames;
    return TablePreviewShape(
      columns: drawn,
      rows: math.min(r, _previewRows),
      moreColumns: c > _previewColumns,
      moreRows: r > _previewRows,
      headers: names == null
          ? List<String>.filled(drawn, '')
          : names.take(drawn).toList(),
    );
  }

  /// The no-preview box text while any field is invalid (Columns wins),
  /// else null.
  String? get noPreviewText {
    if (columns == null) return 'No preview until Columns is 1 to 20';
    if (rows == null) return 'No preview until Rows is 1 to 100';
    return null;
  }

  /// The caption under the preview (`3 columns × 2 rows, plus a header
  /// row`), or null while any field is invalid.
  String? get caption {
    final c = columns;
    final r = rows;
    if (c == null || r == null) return null;
    final columnWord = c == 1 ? 'column' : 'columns';
    final rowWord = r == 1 ? 'row' : 'rows';
    return '$c $columnWord × $r $rowWord, plus a header row';
  }

  /// The insert edit for [body] at [anchorLine] (as `planTableInsert` with
  /// this form's columns, rows and header names), or null when Insert is
  /// disabled.
  AttachmentInsertPlan? plan({
    required String body,
    required int? anchorLine,
    required bool daily,
  }) {
    final c = columns;
    final r = rows;
    if (c == null || r == null) return null;
    return planTableInsert(
      body: body,
      anchorLine: anchorLine,
      daily: daily,
      columns: c,
      rows: r,
      headers: headerNames,
    );
  }

  /// A Columns stepper moves a valid, unlocked value within 1..20.
  bool _canStepColumns(int delta) {
    final value = columns;
    if (columnsLocked || value == null) return false;
    final next = value + delta;
    return next >= 1 && next <= _maxColumns;
  }

  /// A Rows stepper moves a valid value within 1..100.
  bool _canStepRows(int delta) {
    final value = rows;
    if (value == null) return false;
    final next = value + delta;
    return next >= 1 && next <= _maxRows;
  }

  /// [text] with every non-digit dropped.
  static String _digits(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');

  /// [text]'s value when it is a whole number from 1 to [max], else null.
  /// A number too large to parse is out of range.
  static int? _inRange(String text, int max) {
    final value = int.tryParse(text);
    return value != null && value >= 1 && value <= max ? value : null;
  }

  /// Whether a field shows its range error: an invalid value, except an
  /// empty field before it loses focus ([shown]).
  static bool _error(String text, int? value, bool shown) =>
      value == null && (text.isNotEmpty || shown);
}
