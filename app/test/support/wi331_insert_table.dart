// WI #331 (Spec #327 R11, R12, R15-R18, TD2, TD7): shared helpers of the
// desktop Insert table dialog tests (`insert_table_dialog_test.dart`,
// `insert_table_entry_test.dart`). Owned by #331.
//
// Everything runs over the real app and note editor
// (`wi146_attach_harness.dart`): the dialog opens through
// `showInsertTableDialog`, the palette row or the note menu item, and what
// Insert writes is read from `editorControllerProvider`. The expected text,
// placement and caret come from #328's `planTableInsert`, which owns them.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart'
    show palettePreviewProvider;
import 'package:open_memex_app/src/state/palette_preview_state.dart';
import 'package:open_memex_app/src/editor/table_edits.dart';
import 'package:open_memex_app/src/widgets/editor/insert_table_dialog.dart';

import 'app_harness.dart' show pumpFrames;
import 'editor_rows_probe.dart';
import 'wi146_attach_harness.dart';

// Keys (TD7).
const wi331Dialog = Key('insert-table-dialog');
const wi331Columns = Key('insert-table-columns');
const wi331ColumnsMinus = Key('insert-table-columns-minus');
const wi331ColumnsPlus = Key('insert-table-columns-plus');
const wi331Rows = Key('insert-table-rows');
const wi331RowsMinus = Key('insert-table-rows-minus');
const wi331RowsPlus = Key('insert-table-rows-plus');
const wi331Headers = Key('insert-table-headers');
const wi331Preview = Key('insert-table-preview');
const wi331Caption = Key('insert-table-caption');
const wi331ColumnsError = Key('insert-table-columns-error');
const wi331RowsError = Key('insert-table-rows-error');
const wi331NoPreview = Key('insert-table-no-preview');
const wi331Cancel = Key('insert-table-cancel');
const wi331Insert = Key('insert-table-insert');
const wi331MenuItem = Key('note-menu-insert-table');
const wi331PaletteRow = Key('palette-row-command-insertTable');

/// The copy (Spec R11, R15-R17).
const wi331Label = 'Insert table…';
const wi331Description =
    'Opens the Insert table dialog: choose columns and rows, and a markdown '
    'table goes in at the caret.';
const wi331ColumnsRangeError = 'Enter a whole number from 1 to 20.';
const wi331RowsRangeError = 'Enter a whole number from 1 to 100.';
const wi331NoColumnsPreview = 'No preview until Columns is 1 to 20';
const wi331NoRowsPreview = 'No preview until Rows is 1 to 100';

/// D11: what Insert writes with the defaults (C = 3, R = 2, no names).
const wi331D11 =
    '|     |     |     |\n'
    '| --- | --- | --- |\n'
    '|     |     |     |\n'
    '|     |     |     |';

/// The body after #328's insert of a [columns] x [rows] table (with
/// [headers] names) into [body] at [anchorLine], and the caret #328 puts.
({String body, int caret, int tableStart}) wi331Expected(
  String body,
  int? anchorLine, {
  int columns = 3,
  int rows = 2,
  List<String>? headers,
}) {
  final plan = planTableInsert(
    body: body,
    anchorLine: anchorLine,
    daily: false,
    columns: columns,
    rows: rows,
    headers: headers,
  );
  final table = buildTable(columns: columns, rows: rows, headers: headers);
  return (
    body: body.replaceRange(plan.start, plan.end, plan.replacement),
    caret: plan.caret,
    tableStart: plan.start + plan.replacement.indexOf(table),
  );
}

/// Pumps the app on a plain note holding [body] and opens it (no caret).
Future<Wi146Harness> wi331Pump(
  WidgetTester tester, {
  String body = wi146Example,
}) async {
  // Production installs the preview reader through palettePassagesOverrides;
  // without it the palette preview pane stays empty.
  final r = await wi146Pump(
    tester,
    body: body,
    extraOverrides: [
      palettePreviewProvider.overrideWith(PalettePreviewReader.new),
    ],
  );
  await r.open();
  return r;
}

/// Opens the dialog over the open note as the entry points do, and expects
/// it to show.
Future<void> wi331ShowDialog(Wi146Harness r) async {
  unawaited(showInsertTableDialog(r.context));
  await pumpFrames(r.tester);
  expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog shows');
}

/// The editable text of the field keyed [key], or null when it has none
/// (a field drawn as plain text).
EditableText? wi331Editable(WidgetTester tester, Key key) {
  final f = find.descendant(
    of: find.byKey(key),
    matching: find.byType(EditableText),
    matchRoot: true,
  );
  if (f.evaluate().isEmpty) return null;
  return tester.widget<EditableText>(f.first);
}

/// The text the field keyed [key] shows.
String wi331Value(WidgetTester tester, Key key) {
  final editable = wi331Editable(tester, key);
  if (editable != null) return editable.controller.text;
  final texts = find.descendant(
    of: find.byKey(key),
    matching: find.byType(RichText),
  );
  return [
    for (final e in texts.evaluate()) (e.widget as RichText).text.toPlainText(),
  ].join();
}

/// Whether the person can type into the field keyed [key].
bool wi331IsEditable(WidgetTester tester, Key key) {
  final editable = wi331Editable(tester, key);
  return editable != null &&
      !editable.readOnly &&
      editable.focusNode.canRequestFocus;
}

/// Types [text] into the field keyed [key] (the platform replaces its
/// value), then lets the dialog settle.
Future<void> wi331Type(WidgetTester tester, Key key, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(key),
      matching: find.byType(EditableText),
      matchRoot: true,
    ),
    text,
  );
  await tester.pump();
}

/// Whether primary focus is on the widget keyed [key] or inside it.
bool wi331FocusIn(Key key) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  if (context.widget.key == key) return true;
  var found = false;
  context.visitAncestorElements((e) {
    if (e.widget.key == key) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Whether primary focus is on a text field.
bool wi331FocusOnField() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Taps the widget keyed [key] and lets the app settle.
Future<void> wi331Tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await pumpFrames(tester);
}

/// Presses Insert and lets the editor settle (focus, reveal).
Future<void> wi331PressInsert(WidgetTester tester) async {
  await tester.tap(find.byKey(wi331Insert));
  await pumpFrames(tester);
  await tester.pump(const Duration(seconds: 1));
  await pumpFrames(tester);
}

/// The live preview row of text segment 0 holding segment offset [offset].
int wi331RowAt(WidgetTester tester, int offset) {
  final host = rowsHostOf(tester);
  for (var i = 0; i < host.rowCount; i++) {
    final spec = host.rowSpec(i)!;
    if (offset >= spec.textStart && offset <= spec.textEnd) return i;
  }
  throw TestFailure('no row of segment 0 holds offset $offset');
}

/// The `…` cells the preview draws.
Finder get wi331Ellipses => find.descendant(
  of: find.byKey(wi331Preview),
  matching: find.text('…', findRichText: true),
);

/// [text] shown inside the dialog.
Finder wi331InDialog(String text) => find.descendant(
  of: find.byKey(wi331Dialog),
  matching: find.text(text, findRichText: true),
);
