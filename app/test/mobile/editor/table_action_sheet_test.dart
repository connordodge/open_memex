// WI #334 (Spec #327 R4, R5, R9, R10, R21 inside a table, R25, R26, TD7,
// TD11; ledger L7, L9, L10, L16, L17, L23; pack 334 M2, M7, M8): the
// accessory bar's Table button inside a table and the Table action sheet,
// in the Mobile app's editor with the keyboard up (B4's rig, B5's and
// #333's accessory rig).
//
// While the field's caret is on a table line (header, delimiter or body)
// the Table button shows the surface5 pressed fill and reads "Table
// actions" (selected) to VoiceOver, and a tap opens the sheet: the keyboard
// drops, the caption names the caret's cell, ROWS / COLUMNS / ALIGN COLUMN,
// "Insert table…", "Cancel". Each action writes #328's normalized table as
// one controller value change and gives the field the focus back with
// #328's caret. Capture (R25): the caret's cell at open; re-resolved when
// the text changed; nothing when the caret left the table, the note became
// read only or is no longer the open note. Cancel and the scrim give the
// focus back with the selection unchanged.
//
// Expected tables come from #328's `applyTableAction` (the one writer, D1)
// at the caret; a few results are pinned literally too. Field texts mark
// the caret with `‸`.
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show Note;
import 'package:open_memex_app/src/editor/table_edits.dart'
    show TableAction, applyTableAction, normalizeTable, planTableInsert;
import 'package:open_memex_app/src/mobile/editor/insert_table_dialog.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart'
    show mobileDeletedNotesProvider;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, textStyleOf;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A two-column table between two lines (normalized, R6): header
/// `Title | Status`, body rows `Bread | Done` and `Soup | Queued`.
const _plan = 'Groceries\n';
const _header = '| Title | Status |\n';
const _delimiter = '| ----- | ------ |\n';
const _row1 = '| Bread | Done   |\n';
const _row2 = '| Soup  | Queued |\n';
const _after = 'After\n';

/// The caret in body row 2's Status cell ("Qu‸eued").
const _bodyCell = '$_plan$_header$_delimiter$_row1| Soup  | Qu‸eued |\n$_after';

/// The caret in the header row's Status cell ("Sta‸tus").
const _headerCell = '$_plan| Title | Sta‸tus |\n$_delimiter$_row1$_row2$_after';

/// The caret on the delimiter line under Status.
const _delimiterCell = '$_plan$_header| ----- | ---‸--- |\n$_row1$_row2$_after';

/// The caret on the line just after the table.
const _afterTable = '$_plan$_header$_delimiter$_row1${_row2}Af‸ter\n';

/// The caret on the line just before the table.
const _beforeTable = 'Groc‸eries\n$_header$_delimiter$_row1$_row2$_after';

/// A table whose second header cell is blank, the caret in body row 1's
/// second cell.
const _blankHeader =
    'Shopping\n'
    '| Item |     |\n'
    '| ---- | --- |\n'
    '| Milk | 2‸   |\n';

/// A one-column table, the caret in its body row.
const _oneColumn =
    'Shopping\n'
    '| Item |\n'
    '| ---- |\n'
    '| Mi‸lk |\n';

/// [_bodyCell] with the Status column's delimiter written [delimiter]
/// (normalized).
String _aligned(String delimiter) {
  final table = normalizeTable(
    '| Title | Status |\n| ----- | $delimiter |\n| Bread | Done |\n'
    '| Soup | Queued |',
  );
  final caret = table.indexOf('Queued') + 2;
  return '$_plan${table.replaceRange(caret, caret, '‸')}\n$_after';
}

Finder _sheet() => find.byKey(wi334SheetKey);

Finder _inSheet(Finder finder) =>
    find.descendant(of: _sheet(), matching: finder);

/// The Table button's semantics.
SemanticsData _tableNode(WidgetTester tester) {
  expect(find.byKey(wi333TableKey), findsOneWidget, reason: 'Table button');
  return tester.getSemantics(find.byKey(wi333TableKey)).getSemanticsData();
}

/// The fill on the Table button's 36x36 face (null when none).
Color? _faceFill(WidgetTester tester) =>
    wi333Decoration(tester, find.byKey(wi333TableKey))?.color;

/// Brings the Table button into view (the nudge played out) so its state
/// can be read.
Future<void> _showTableButton(WidgetTester tester) async {
  await wi333SettleNudge(tester);
  await tester.ensureVisible(find.byKey(wi333TableKey));
  await tester.pump();
}

/// The semantics of the sheet item [key].
SemanticsData _node(WidgetTester tester, Key key) {
  expect(find.byKey(key), findsOneWidget, reason: '$key is built');
  return tester.getSemantics(find.byKey(key)).getSemanticsData();
}

bool _enabled(WidgetTester tester, Key key) =>
    _node(tester, key).flagsCollection.isEnabled != Tristate.isFalse;

bool _selected(WidgetTester tester, Key key) =>
    _node(tester, key).flagsCollection.isSelected == Tristate.isTrue;

/// The style of [label] drawn under [key].
TextStyle _labelStyle(WidgetTester tester, Key key, String label) =>
    textStyleOf(
      tester,
      find.descendant(of: find.byKey(key), matching: find.text(label)),
    );

/// The one Icon under [key]: its glyph and the colour it paints.
(IconData?, Color?) _icon(WidgetTester tester, Key key) {
  final icon = find.descendant(
    of: find.byKey(key),
    matching: find.byType(Icon),
  );
  expect(icon, findsOneWidget, reason: 'one icon in $key');
  final style = tester
      .widget<RichText>(
        find.descendant(of: icon, matching: find.byType(RichText)),
      )
      .text
      .style!;
  return (tester.widget<Icon>(icon).icon, style.color);
}

/// Every text in the sheet's caption (above ROWS), top first.
List<String> _captionLines(WidgetTester tester) {
  final rows = tester.getRect(_inSheet(find.text('ROWS'))).top;
  final texts = <(double, String)>[];
  for (final element in _inSheet(find.byType(RichText)).evaluate()) {
    final rich = element.widget as RichText;
    final box = element.renderObject! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    final text = rich.text.toPlainText().trim();
    if (top < rows && text.isNotEmpty) texts.add((top, text));
  }
  texts.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, t) in texts) t];
}

/// Activates the sheet item [key] twice from VoiceOver in one frame (a
/// double activation, no frame between): both reach the item's handler.
Future<void> _activateTwice(WidgetTester tester, Key key) async {
  final semantics = tester.ensureSemantics();
  await tester.pump();
  final node = tester.getSemantics(find.byKey(key));
  node.owner!.performAction(node.id, SemanticsAction.tap);
  node.owner!.performAction(node.id, SemanticsAction.tap);
  semantics.dispose();
}

void main() {
  holdFontFetches();
  wi298UseShippedFonts();

  group('AC1 the Table button in a table', () {
    for (final (name, marked) in [
      (
        'with the caret on a body line the Table button shows the pressed fill and reads Table actions selected',
        _bodyCell,
      ),
      (
        'with the caret on the header line the Table button shows the pressed fill and reads Table actions selected',
        _headerCell,
      ),
      (
        'with the caret on the delimiter line the Table button shows the pressed fill and reads Table actions selected',
        _delimiterCell,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, marked);
        await _showTableButton(tester);

        expect(_faceFill(tester), OmColors.surface5, reason: 'pressed fill');
        final face = wi333Decoration(tester, find.byKey(wi333TableKey))!;
        expect(face.borderRadius, BorderRadius.circular(8), reason: 'r8');
        final node = _tableNode(tester);
        expect(node.label, 'Table actions');
        expect(node.flagsCollection.isButton, isTrue);
        expect(node.flagsCollection.isSelected, Tristate.isTrue);
        expect(node.hasAction(SemanticsAction.tap), isTrue);
        expect(
          tester.getSemantics(find.byKey(wi333TableKey)).childrenCount,
          0,
          reason: 'a leaf',
        );
        semantics.dispose();
      }, variant: _ios);
    }

    for (final (name, marked) in [
      (
        'with the caret on the line after a table the Table button reads Insert table with no fill',
        _afterTable,
      ),
      (
        'with the caret on the line before a table the Table button reads Insert table with no fill',
        _beforeTable,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, marked);
        await _showTableButton(tester);

        expect(_faceFill(tester), isNot(OmColors.surface5), reason: 'idle');
        final node = _tableNode(tester);
        expect(node.label, 'Insert table');
        expect(node.flagsCollection.isButton, isTrue);
        expect(
          node.flagsCollection.isSelected,
          isNot(Tristate.isTrue),
          reason: 'not selected outside a table',
        );
        semantics.dispose();
      }, variant: _ios);
    }

    testWidgets(
      'the Table button follows the caret into and out of a table without a tap',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _afterTable);
        await _showTableButton(tester);
        expect(_tableNode(tester).label, 'Insert table');

        // The caret moves into the table: a selection change only.
        final (text, _) = wi334Parse(_bodyCell);
        final (_, inTable) = wi334Parse(_bodyCell);
        expect(wi262Controller(tester).text, text);
        wi262Controller(tester).selection = TextSelection.collapsed(
          offset: inTable,
        );
        await tester.pump();
        await tester.pump();

        expect(_tableNode(tester).label, 'Table actions');
        expect(_tableNode(tester).flagsCollection.isSelected, Tristate.isTrue);
        expect(_faceFill(tester), OmColors.surface5);

        final (_, outside) = wi334Parse(_afterTable);
        wi262Controller(tester).selection = TextSelection.collapsed(
          offset: outside,
        );
        await tester.pump();
        await tester.pump();

        expect(_tableNode(tester).label, 'Insert table');
        expect(
          _tableNode(tester).flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
        expect(_faceFill(tester), isNot(OmColors.surface5));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'outside a table the Table button opens the Insert table dialog and no sheet',
      (tester) async {
        await wi334EditorWith(tester, _afterTable);

        await wi333TapTable(tester);

        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
        expect(_sheet(), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'in a table a tap on the Table button opens the Table action sheet and no dialog',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);

        await wi333TapTable(tester);

        expect(_sheet(), findsOneWidget);
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi334Field(tester), _bodyCell, reason: 'nothing written yet');
      },
      variant: _ios,
    );

    testWidgets(
      'in a table the VoiceOver tap on the Table button opens the sheet',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _bodyCell);
        await _showTableButton(tester);
        final node = tester.getSemantics(find.byKey(wi333TableKey));

        node.owner!.performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);

        expect(_sheet(), findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'two taps on the Table button in a table in the same frame open one sheet',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await _showTableButton(tester);
        final at = tester.getCenter(find.byKey(wi333TableKey));

        await tester.tapAt(at);
        await tester.tapAt(at);
        await settleMobile(tester);

        expect(_sheet(), findsOneWidget);
        await wi334KeyboardDrops(tester);
        await wi334Tap(tester, wi334CancelKey);
        expect(_sheet(), findsNothing, reason: 'one Cancel closes every sheet');
        expect(find.byKey(mobileEditorFieldKey), findsOneWidget);
        expect(wi334Field(tester), _bodyCell);
      },
      variant: _ios,
    );

    testWidgets(
      'on a read only note the Table button in a table changes nothing',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);

        await wi333TapTable(tester);
        // Whether or not a sheet opened, no action of it writes.
        if (_sheet().evaluate().isNotEmpty) {
          await wi334KeyboardDrops(tester);
          await wi334Tap(tester, wi334AddRowBelowKey);
        }

        expect(_sheet(), findsNothing);
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi262Controller(tester).text, wi334Parse(_bodyCell).$1);
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );
  });

  group('AC2 the sheet opens with the keyboard dropped and a caption', () {
    testWidgets('the sheet opens with the keyboard dropped', (tester) async {
      await wi334EditorWith(tester, _bodyCell);
      expect(wi262FieldFocused(tester), isTrue, reason: 'typing');

      await wi334OpenSheet(tester, keyboardDrops: false);

      // The field gave up the focus, so iOS drops the keyboard.
      expect(wi262FieldFocused(tester), isFalse, reason: 'keyboard dropped');
      expect(wi333AnyFieldFocused(tester), isFalse, reason: 'no field');
      expect(wi334Field(tester), _bodyCell, reason: 'selection kept');

      await wi334KeyboardDrops(tester);

      expect(_sheet(), findsOneWidget, reason: 'the sheet stays up');
      expect(
        find.byKey(wi333TableKey),
        findsNothing,
        reason: 'the keyboard row and its bar left with the keyboard',
      );
    }, variant: _ios);

    for (final (name, marked, caption) in [
      (
        'the caption names a body cell Row 2, Status column',
        _bodyCell,
        'Row 2, Status column',
      ),
      (
        'the caption names a header cell Header row, Status column',
        _headerCell,
        'Header row, Status column',
      ),
      (
        'the caption names a delimiter caret by its header cell Header row, Status column',
        _delimiterCell,
        'Header row, Status column',
      ),
      (
        'the caption names a column with a blank header cell Column 2 as Row 1, Column 2',
        _blankHeader,
        'Row 1, Column 2',
      ),
    ]) {
      testWidgets(name, (tester) async {
        await wi334EditorWith(tester, marked);

        await wi334OpenSheet(tester);

        expect(_captionLines(tester), ['Table', caption]);
      }, variant: _ios);
    }

    testWidgets(
      'the caption is Table at 15 w600 fg0 over the cell line at 13 fg2',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        final title = textStyleOf(tester, _inSheet(find.text('Table')));
        expect(title.fontSize, 15);
        expect(title.fontWeight, FontWeight.w600);
        expect(title.color, OmColors.fg0);
        final cell = textStyleOf(
          tester,
          _inSheet(find.text('Row 2, Status column')),
        );
        expect(cell.fontSize, 13);
        expect(cell.color, OmColors.fg2);
        expect(
          tester.getRect(_inSheet(find.text('Table'))).bottom,
          lessThanOrEqualTo(
            tester.getRect(_inSheet(find.text('Row 2, Status column'))).top,
          ),
          reason: 'Table over the cell line',
        );
      },
      variant: _ios,
    );
  });

  group('AC3 the sheet lists its sections M7', () {
    testWidgets(
      'the sheet lists ROWS COLUMNS ALIGN COLUMN Insert table and Cancel in order',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        double top(Finder f) {
          expect(f, findsOneWidget, reason: '$f');
          return tester.getRect(f).top;
        }

        final order = <(String, Finder)>[
          ('caption', _inSheet(find.text('Row 2, Status column'))),
          ('ROWS', _inSheet(find.text('ROWS'))),
          ('add row above', find.byKey(wi334AddRowAboveKey)),
          ('add row below', find.byKey(wi334AddRowBelowKey)),
          ('delete row', find.byKey(wi334DeleteRowKey)),
          ('COLUMNS', _inSheet(find.text('COLUMNS'))),
          ('add column left', find.byKey(wi334AddColumnLeftKey)),
          ('add column right', find.byKey(wi334AddColumnRightKey)),
          ('delete column', find.byKey(wi334DeleteColumnKey)),
          ('ALIGN COLUMN', _inSheet(find.text('ALIGN COLUMN'))),
          ('align', find.byKey(wi334AlignLeftKey)),
          ('insert table', find.byKey(wi334InsertTableKey)),
          ('cancel', find.byKey(wi334CancelKey)),
        ];
        for (var i = 1; i < order.length; i++) {
          expect(
            top(order[i].$2),
            greaterThan(top(order[i - 1].$2)),
            reason: '${order[i].$1} below ${order[i - 1].$1}',
          );
        }
        for (final (key, label, _) in wi334Actions) {
          expect(
            find.descendant(of: find.byKey(key), matching: find.text(label)),
            findsOneWidget,
            reason: '$key reads $label',
          );
          expect(
            find.descendant(of: _sheet(), matching: find.byKey(key)),
            findsOneWidget,
            reason: '$key is in the sheet',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(wi334InsertTableKey),
            matching: find.text('Insert table…'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi334CancelKey),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        final left = tester.getRect(find.byKey(wi334AlignLeftKey));
        final center = tester.getRect(find.byKey(wi334AlignCenterKey));
        final right = tester.getRect(find.byKey(wi334AlignRightKey));
        expect(center.center.dy, closeTo(left.center.dy, 0.5), reason: 'row');
        expect(right.center.dy, closeTo(left.center.dy, 0.5), reason: 'row');
        expect(left.right, lessThanOrEqualTo(center.left + 0.5));
        expect(center.right, lessThanOrEqualTo(right.left + 0.5));
      },
      variant: _ios,
    );

    testWidgets('each sheet item is one VoiceOver button named by its label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await wi334EditorWith(tester, _bodyCell);
      await wi334OpenSheet(tester);

      for (final (key, label) in [
        for (final (key, label, _) in wi334Actions) (key, label),
        (wi334InsertTableKey, 'Insert table…'),
        (wi334CancelKey, 'Cancel'),
      ]) {
        final node = tester.getSemantics(find.byKey(key));
        final data = node.getSemanticsData();
        expect(data.label, label, reason: '$key');
        expect(data.flagsCollection.isButton, isTrue, reason: '$key');
        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: '$key');
        expect(node.childrenCount, 0, reason: '$key is a leaf');
      }
      semantics.dispose();
    }, variant: _ios);

    for (final (name, delimiter, selected) in [
      (
        'a column with no alignment shows Left selected in the Align control',
        '---',
        wi334AlignLeftKey,
      ),
      (
        'a left aligned column shows Left selected in the Align control',
        ':---',
        wi334AlignLeftKey,
      ),
      (
        'a centred column shows Center selected in the Align control',
        ':---:',
        wi334AlignCenterKey,
      ),
      (
        'a right aligned column shows Right selected in the Align control',
        '---:',
        wi334AlignRightKey,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _aligned(delimiter));
        await wi334OpenSheet(tester);

        for (final (key, label) in [
          (wi334AlignLeftKey, 'Left'),
          (wi334AlignCenterKey, 'Center'),
          (wi334AlignRightKey, 'Right'),
        ]) {
          final on = key == selected;
          expect(_selected(tester, key), on, reason: '$label selected: $on');
          expect(
            _node(tester, key).flagsCollection.isButton,
            isTrue,
            reason: '$label is a button',
          );
          final fill = wi333Decoration(tester, find.byKey(key))?.color;
          final style = _labelStyle(tester, key, label);
          final (_, iconColor) = _icon(tester, key);
          if (on) {
            expect(fill, OmColors.surface5, reason: '$label fill');
            expect(style.color, OmColors.fg0, reason: '$label colour');
            expect(style.fontWeight, FontWeight.w600, reason: '$label w600');
            expect(iconColor, OmColors.fg0, reason: '$label icon');
          } else {
            expect(fill, isNot(OmColors.surface5), reason: '$label idle');
            expect(style.color, OmColors.fg1, reason: '$label colour');
            expect(style.fontWeight ?? FontWeight.w400, FontWeight.w400);
            expect(iconColor, OmColors.fg1, reason: '$label icon');
          }
        }
        semantics.dispose();
      }, variant: _ios);
    }

    testWidgets(
      'on a body cell the row and column items are accent and the Delete items danger with their icons',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        for (final (key, label, icon, color) in [
          (
            wi334AddRowAboveKey,
            'Add Row Above',
            LucideIcons.arrowUpToLine,
            OmColors.accent,
          ),
          (
            wi334AddRowBelowKey,
            'Add Row Below',
            LucideIcons.arrowDownToLine,
            OmColors.accent,
          ),
          (wi334DeleteRowKey, 'Delete Row', LucideIcons.trash, OmColors.danger),
          (
            wi334AddColumnLeftKey,
            'Add Column Left',
            LucideIcons.arrowLeftToLine,
            OmColors.accent,
          ),
          (
            wi334AddColumnRightKey,
            'Add Column Right',
            LucideIcons.arrowRightToLine,
            OmColors.accent,
          ),
          (
            wi334DeleteColumnKey,
            'Delete Column',
            LucideIcons.trash,
            OmColors.danger,
          ),
        ]) {
          final style = _labelStyle(tester, key, label);
          expect(style.color, color, reason: '$label colour');
          expect(style.fontSize, 17, reason: '$label 17');
          final (glyph, iconColor) = _icon(tester, key);
          expect(glyph, icon, reason: '$label icon');
          expect(iconColor, color, reason: '$label icon colour');
          expect(_enabled(tester, key), isTrue, reason: '$label enabled');
        }
        final insert = _labelStyle(
          tester,
          wi334InsertTableKey,
          'Insert table…',
        );
        expect(insert.color, OmColors.accent);
        expect(insert.fontSize, 17);
        expect(_icon(tester, wi334InsertTableKey).$1, LucideIcons.table2);
        final cancel = _labelStyle(tester, wi334CancelKey, 'Cancel');
        expect(cancel.color, OmColors.accent);
        expect(cancel.fontSize, 19);
        expect(cancel.fontWeight, FontWeight.w600);
        for (final section in ['ROWS', 'COLUMNS', 'ALIGN COLUMN']) {
          final style = textStyleOf(tester, _inSheet(find.text(section)));
          expect(style.fontSize, 11, reason: section);
          expect(style.color, OmColors.fg2, reason: section);
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the sheet sits 8 from the sides above the safe area in three groups as M7 draws',
      (tester) async {
        tester.view.padding = const FakeViewPadding(bottom: 34);
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        final sheet = tester.getRect(_sheet());
        expect(sheet.left, closeTo(8, 0.5));
        expect(sheet.width, closeTo(374, 0.5));
        expect(sheet.bottom, closeTo(810, 0.5), reason: '34 above the bottom');
        final cancel = tester.getRect(find.byKey(wi334CancelKey));
        expect(cancel.width, closeTo(374, 0.5));
        expect(cancel.height, closeTo(56, 1));
        expect(cancel.bottom, closeTo(810, 0.5));
        final insert = tester.getRect(find.byKey(wi334InsertTableKey));
        expect(insert.width, closeTo(374, 0.5));
        expect(insert.height, closeTo(50, 1));
        expect(insert.bottom, closeTo(cancel.top - 8, 1), reason: '8 apart');
        final align = tester.getRect(find.byKey(wi334AlignLeftKey));
        expect(
          insert.top - 8,
          greaterThan(align.bottom),
          reason: 'the main group ends above the Insert table group',
        );

        final rows = [
          for (final (key, _, _) in wi334Actions.take(6))
            tester.getRect(find.byKey(key)),
        ];
        for (final (i, row) in rows.indexed) {
          expect(row.left, closeTo(8, 0.5), reason: 'row $i');
          expect(row.width, closeTo(374, 0.5), reason: 'row $i');
          expect(row.height, inInclusiveRange(45.5, 47.5), reason: 'row $i');
        }
        for (final (a, b) in [(0, 1), (1, 2), (3, 4), (4, 5)]) {
          expect(
            rows[b].top - rows[a].top,
            closeTo(47, 1),
            reason: 'rows $a and $b: 46 and a 1 px separator',
          );
        }

        final left = tester.getRect(find.byKey(wi334AlignLeftKey));
        final center = tester.getRect(find.byKey(wi334AlignCenterKey));
        final right = tester.getRect(find.byKey(wi334AlignRightKey));
        for (final (name, segment) in [
          ('Left', left),
          ('Center', center),
          ('Right', right),
        ]) {
          expect(segment.width, closeTo(114, 1), reason: '$name 114 wide');
          expect(segment.height, inInclusiveRange(35.5, 44.5), reason: name);
        }
        expect(left.left, closeTo(8 + 12 + 2, 1), reason: 'inset 12 + 2');
        expect(center.left - left.right, closeTo(2, 1), reason: 'gap 2');
        expect(right.left - center.right, closeTo(2, 1), reason: 'gap 2');
        expect(right.right, closeTo(382 - 12 - 2, 1));
      },
      variant: _ios,
    );
  });

  group('AC4 disabled items', () {
    for (final (name, marked) in [
      (
        'on the header row Add Row Above and Delete Row are disabled in fg3',
        _headerCell,
      ),
      (
        'on the delimiter line Add Row Above and Delete Row are disabled in fg3',
        _delimiterCell,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, marked);
        await wi334OpenSheet(tester);

        for (final (key, label, _) in wi334Actions.take(6)) {
          final disabled =
              key == wi334AddRowAboveKey || key == wi334DeleteRowKey;
          expect(_enabled(tester, key), !disabled, reason: '$label enabled');
          final style = _labelStyle(tester, key, label);
          final (_, iconColor) = _icon(tester, key);
          if (disabled) {
            expect(style.color, OmColors.fg3, reason: '$label fg3');
            expect(iconColor, OmColors.fg3, reason: '$label icon fg3');
          } else {
            final color = key == wi334DeleteColumnKey
                ? OmColors.danger
                : OmColors.accent;
            expect(style.color, color, reason: '$label colour');
            expect(iconColor, color, reason: '$label icon colour');
          }
        }
        semantics.dispose();
      }, variant: _ios);
    }

    testWidgets(
      'with one column Delete Column is disabled in fg3 and Delete Row stays danger',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _oneColumn);
        await wi334OpenSheet(tester);

        expect(_enabled(tester, wi334DeleteColumnKey), isFalse);
        expect(
          _labelStyle(tester, wi334DeleteColumnKey, 'Delete Column').color,
          OmColors.fg3,
        );
        expect(_icon(tester, wi334DeleteColumnKey).$2, OmColors.fg3);
        expect(_enabled(tester, wi334DeleteRowKey), isTrue);
        expect(
          _labelStyle(tester, wi334DeleteRowKey, 'Delete Row').color,
          OmColors.danger,
        );
        for (final key in [
          wi334AddRowAboveKey,
          wi334AddRowBelowKey,
          wi334AddColumnLeftKey,
          wi334AddColumnRightKey,
        ]) {
          expect(_enabled(tester, key), isTrue, reason: '$key');
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    for (final (name, marked, key) in [
      (
        'a tap on disabled Add Row Above does nothing and keeps the sheet open',
        _headerCell,
        wi334AddRowAboveKey,
      ),
      (
        'a tap on disabled Delete Row does nothing and keeps the sheet open',
        _headerCell,
        wi334DeleteRowKey,
      ),
      (
        'a tap on disabled Delete Column does nothing and keeps the sheet open',
        _oneColumn,
        wi334DeleteColumnKey,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await wi334EditorWith(tester, marked);
        await wi334OpenSheet(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await wi334Tap(tester, key);

        expect(stop(), isEmpty, reason: 'no value change');
        expect(_sheet(), findsOneWidget, reason: 'still open');
        expect(wi334Field(tester), marked);
      }, variant: _ios);
    }
  });

  group('AC5 actions write the table as one change', () {
    for (final (name, key, action) in [
      (
        'Add Row Above writes the normalized table as one change with the caret the table writer gives',
        wi334AddRowAboveKey,
        TableAction.addRowAbove,
      ),
      (
        'Add Row Below writes the normalized table as one change with the caret the table writer gives',
        wi334AddRowBelowKey,
        TableAction.addRowBelow,
      ),
      (
        'Delete Row writes the normalized table as one change with the caret the table writer gives',
        wi334DeleteRowKey,
        TableAction.deleteRow,
      ),
      (
        'Add Column Left writes the normalized table as one change with the caret the table writer gives',
        wi334AddColumnLeftKey,
        TableAction.addColumnLeft,
      ),
      (
        'Add Column Right writes the normalized table as one change with the caret the table writer gives',
        wi334AddColumnRightKey,
        TableAction.addColumnRight,
      ),
      (
        'Delete Column writes the normalized table as one change with the caret the table writer gives',
        wi334DeleteColumnKey,
        TableAction.deleteColumn,
      ),
      (
        'Align Left writes the normalized table as one change with the caret the table writer gives',
        wi334AlignLeftKey,
        TableAction.alignLeft,
      ),
      (
        'Align Center writes the normalized table as one change with the caret the table writer gives',
        wi334AlignCenterKey,
        TableAction.alignCenter,
      ),
      (
        'Align Right writes the normalized table as one change with the caret the table writer gives',
        wi334AlignRightKey,
        TableAction.alignRight,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        final field = wi262Controller(tester);
        final stop = wi334RecordValues(field);

        await wi334Tap(tester, key);

        final values = stop();
        final expected = wi334Applied(_bodyCell, action)!;
        expect(expected, isNot(_bodyCell), reason: 'the action edits');
        expect(_sheet(), findsNothing, reason: 'closed');
        expect(wi334Field(tester), expected);
        expect(values, hasLength(1), reason: 'one controller value change');
        expect(
          wi334Mark(values.single.text, values.single.selection),
          expected,
          reason: 'the one value already holds the caret',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
        await rig.advance(tester, const Duration(seconds: 3));
        final written = wi334Parse(expected).$1;
        final table = written.substring(
          _plan.length,
          written.length - _after.length,
        );
        expect(
          rig.savedBodies(wi261TodayNote).last,
          contains(table),
          reason: 'the edit is saved as typing is',
        );
      }, variant: _ios);
    }

    testWidgets(
      'Add Row Below puts the caret in the new row cell of the caret column',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        await wi334Tap(tester, wi334AddRowBelowKey);

        expect(
          wi334Field(tester),
          '$_plan$_header$_delimiter$_row1$_row2|       | ‸       |\n$_after',
        );
        expect(wi262FieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'Add Column Right on a header cell adds the column right of it with the caret in its header cell',
      (tester) async {
        await wi334EditorWith(tester, _headerCell);
        await wi334OpenSheet(tester);

        await wi334Tap(tester, wi334AddColumnRightKey);

        expect(
          wi334Field(tester),
          '$_plan'
          '| Title | Status | ‸    |\n'
          '| ----- | ------ | --- |\n'
          '| Bread | Done   |     |\n'
          '| Soup  | Queued |     |\n'
          '$_after',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'an action that leaves the text as it is closes the sheet with no edit',
      (tester) async {
        final marked = _aligned(':---');
        expect(
          wi334Applied(marked, TableAction.alignLeft),
          isNull,
          reason: 'the column is already Left',
        );
        final rig = await wi334EditorWith(tester, marked);
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await wi334OpenSheet(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await wi334Tap(tester, wi334AlignLeftKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(stop(), isEmpty, reason: 'no value change');
        expect(wi334Field(tester), marked);
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );
  });

  group('AC6 capture while the sheet is up', () {
    testWidgets(
      'with the text unchanged the action uses the cell captured at open after the selection moved',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // The selection moves to row 1 while the sheet is up; the text does
        // not change.
        const moved =
            '$_plan$_header$_delimiter| Br‸ead | Done   |\n$_row2$_after';
        final (_, movedCaret) = wi334Parse(moved);
        wi262Controller(tester).selection = TextSelection.collapsed(
          offset: movedCaret,
        );
        await settleMobile(tester);

        await wi334Tap(tester, wi334DeleteRowKey);

        final expected = wi334Applied(_bodyCell, TableAction.deleteRow)!;
        expect(
          expected,
          isNot(wi334Applied(moved, TableAction.deleteRow)),
          reason: 'the two cells give different results',
        );
        expect(wi334Field(tester), expected, reason: 'row 2 deleted');
      },
      variant: _ios,
    );

    testWidgets(
      'after a refill while the sheet is up the action uses the current caret cell',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // A refill: a row arrives above, the caret now in row 1's Title.
        const refilled =
            '$_plan$_header$_delimiter'
            '| Mi‸lk  | Done   |\n'
            '$_row1$_row2$_after';
        final (text, caret) = wi334Parse(refilled);
        wi262Controller(tester).value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: caret),
        );
        await settleMobile(tester);

        await wi334Tap(tester, wi334DeleteRowKey);

        final expected = wi334Applied(refilled, TableAction.deleteRow)!;
        // The captured offset in the refilled text is a different cell.
        final (_, captured) = wi334Parse(_bodyCell);
        expect(
          expected,
          isNot(
            wi334Applied(
              wi334Mark(text, TextSelection.collapsed(offset: captured)),
              TableAction.deleteRow,
            ),
          ),
          reason: 'the captured and current cells give different results',
        );
        expect(_sheet(), findsNothing);
        expect(wi334Field(tester), expected, reason: 'Milk row deleted');
        expect(wi262FieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'when a refill left the caret outside the table the action changes nothing and closes the sheet',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        const refilled =
            'Groceries\nBuy fl‸our\n$_header$_delimiter$_row1$_row2';
        final (text, caret) = wi334Parse(refilled);
        wi262Controller(tester).value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: caret),
        );
        await settleMobile(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await wi334Tap(tester, wi334AddRowBelowKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(stop(), isEmpty, reason: 'no value change');
        expect(wi262Controller(tester).text, text);
      },
      variant: _ios,
    );

    testWidgets(
      'when the note became read only while the sheet was up the action changes nothing and closes it',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await wi334OpenSheet(tester);
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);
        final field = wi262Controller(tester);

        await wi334Tap(tester, wi334AddRowBelowKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(field.text, wi334Parse(_bodyCell).$1);
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );

    testWidgets(
      'when another note opened while the sheet was up the action changes nothing and closes it',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await rig.advance(tester, const Duration(seconds: 3));
        final field = wi262Controller(tester);
        await wi334OpenSheet(tester);
        rig
            .read(editorControllerProvider.notifier)
            .loadNote(
              Note(
                id: wi261TopicNote,
                title: wi261TopicTitle,
                contentMd: wi261TopicBody,
                frontmatter: '{"role":"topic"}',
                version: 1,
                createdAt: 1794000000000,
                updatedAt: 1795000000000,
                tags: const [],
              ),
            );
        await settleMobile(tester);

        await wi334Tap(tester, wi334AddRowBelowKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(field.text, wi334Parse(_bodyCell).$1, reason: 'old field');
        await rig.advance(tester, const Duration(seconds: 3));
        final added = wi334Parse(
          wi334Applied(_bodyCell, TableAction.addRowBelow)!,
        ).$1;
        for (final body in [
          ...rig.savedBodies(wi261TodayNote),
          ...rig.savedBodies(wi261TopicNote),
        ]) {
          expect(body, isNot(contains(added)), reason: 'no row added');
        }
      },
      variant: _ios,
    );
  });

  group('AC7 Cancel and the scrim', () {
    for (final (name, dismiss)
        in <(String, Future<void> Function(WidgetTester))>[
          (
            'Cancel closes the sheet with the text and selection unchanged and the focus back',
            (tester) async {
              await tester.tap(shown(find.byKey(wi334CancelKey)));
            },
          ),
          (
            'a scrim tap closes the sheet with the text and selection unchanged and the focus back',
            (tester) async {
              final sheet = tester.getRect(_sheet());
              expect(sheet.top, greaterThan(40), reason: 'scrim above it');
              await tester.tapAt(Offset(195, sheet.top / 2));
            },
          ),
        ]) {
      testWidgets(name, (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await wi334OpenSheet(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await dismiss(tester);
        await settleMobile(tester);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(stop(), isEmpty, reason: 'no value change');
        expect(wi334Field(tester), _bodyCell);
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      }, variant: _ios);
    }
  });

  group('AC8 Insert table from the sheet', () {
    testWidgets(
      'Insert table in the sheet closes the sheet and opens the Insert table dialog',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        await wi334Tap(tester, wi334InsertTableKey);

        expect(_sheet(), findsNothing, reason: 'the sheet closed');
        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
        expect(wi334Field(tester), _bodyCell, reason: 'nothing written yet');
      },
      variant: _ios,
    );

    testWidgets(
      'Insert from the sheet puts the new table after the current one',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        await wi334Tap(tester, wi334InsertTableKey);

        await wi334Tap(tester, mobileInsertTableInsertKey);

        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        // #328's plan at the caret's line (row 2 of the table, line 4).
        final (typed, caret) = wi334Parse(_bodyCell);
        final plan = planTableInsert(
          body: typed,
          anchorLine: '\n'.allMatches(typed.substring(0, caret)).length,
          daily: false,
          columns: 3,
          rows: 2,
        );
        expect(
          wi334Field(tester),
          wi334Mark(
            typed.replaceRange(plan.start, plan.end, plan.replacement),
            TextSelection.collapsed(offset: plan.caret),
          ),
        );
        expect(
          wi334Field(tester),
          '$_plan$_header$_delimiter$_row1$_row2'
          '\n'
          '| ‸    |     |     |\n'
          '| --- | --- | --- |\n'
          '|     |     |     |\n'
          '|     |     |     |\n'
          '\n'
          '$_after',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );
  });

  group('AC8 Insert table from the sheet follows the sheet caret', () {
    /// The field after "Insert table…" and Insert from [_bodyCell]'s table:
    /// the new table after the current one (#328's plan at the caret's
    /// line), its first cell holding the caret.
    String afterCurrentTable() {
      final (typed, caret) = wi334Parse(_bodyCell);
      final plan = planTableInsert(
        body: typed,
        anchorLine: '\n'.allMatches(typed.substring(0, caret)).length,
        daily: false,
        columns: 3,
        rows: 2,
      );
      return wi334Mark(
        typed.replaceRange(plan.start, plan.end, plan.replacement),
        TextSelection.collapsed(offset: plan.caret),
      );
    }

    /// Sets the field's selection (no text change) and lets it land.
    Future<void> select(WidgetTester tester, TextSelection selection) async {
      wi262Controller(tester).selection = selection;
      await tester.pump();
      await tester.pump();
    }

    testWidgets(
      'Insert from the sheet with a reversed range puts the new table after the current table not after the base line',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        final (text, _) = wi334Parse(_bodyCell);
        // Base in the line after the table, extent in row 2's Status cell:
        // the selection's end is the After line, the sheet's caret the cell.
        await select(
          tester,
          TextSelection(
            baseOffset: text.indexOf('After') + 2,
            extentOffset: text.indexOf('Queued') + 2,
          ),
        );
        await wi334OpenSheet(tester);
        await wi334Tap(tester, wi334InsertTableKey);
        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);

        await wi334Tap(tester, mobileInsertTableInsertKey);

        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi334Field(tester), afterCurrentTable());
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    testWidgets(
      'Cancel in the Insert table dialog opened from the sheet with a reversed range leaves the text and the range as they were',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        final (text, _) = wi334Parse(_bodyCell);
        final range = TextSelection(
          baseOffset: text.indexOf('After') + 2,
          extentOffset: text.indexOf('Queued') + 2,
        );
        await select(tester, range);
        await wi334OpenSheet(tester);
        await wi334Tap(tester, wi334InsertTableKey);

        await wi334Tap(tester, mobileInsertTableCancelKey);

        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi262Controller(tester).text, text, reason: 'no table');
        expect(
          wi262Controller(tester).selection,
          range,
          reason: 'the range (base and extent) is back',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    testWidgets(
      'with the text unchanged Insert from the sheet puts the new table after the table captured at open after the selection moved off it',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        final (text, _) = wi334Parse(_bodyCell);
        // The selection moves to the line after the table while the sheet
        // is up; the text does not change.
        wi262Controller(tester).selection = TextSelection.collapsed(
          offset: text.indexOf('After') + 2,
        );
        await settleMobile(tester);
        await wi334Tap(tester, wi334InsertTableKey);

        await wi334Tap(tester, mobileInsertTableInsertKey);

        expect(wi334Field(tester), afterCurrentTable());
      },
      variant: _ios,
    );

    testWidgets(
      'Cancel in the Insert table dialog after the selection moved while the sheet was up leaves the moved selection',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        final (text, _) = wi334Parse(_bodyCell);
        final moved = TextSelection.collapsed(
          offset: text.indexOf('After') + 2,
        );
        wi262Controller(tester).selection = moved;
        await settleMobile(tester);
        await wi334Tap(tester, wi334InsertTableKey);

        await wi334Tap(tester, mobileInsertTableCancelKey);

        expect(wi262Controller(tester).text, text);
        expect(wi262Controller(tester).selection, moved);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refill while the sheet is up Insert from the sheet puts the new table after the table the current caret is in',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // A refill: a second table further down holds the caret.
        const refilled =
            'Intro\n\nNotes\n\n$_header$_delimiter$_row1$_row2\n'
            '| One | Two |\n| --- | --- |\n| a   | b‸   |\n\nEnd\n';
        final (text, caret) = wi334Parse(refilled);
        wi262Controller(tester).value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: caret),
        );
        await settleMobile(tester);
        await wi334Tap(tester, wi334InsertTableKey);

        await wi334Tap(tester, mobileInsertTableInsertKey);

        final plan = planTableInsert(
          body: text,
          anchorLine: '\n'.allMatches(text.substring(0, caret)).length,
          daily: false,
          columns: 3,
          rows: 2,
        );
        expect(
          wi262Controller(tester).text,
          text.replaceRange(plan.start, plan.end, plan.replacement),
          reason: 'after the second table, the current one',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'when a refill left the caret outside the table Insert table in the sheet opens no dialog and changes nothing',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        const refilled =
            'Groceries\nBuy fl‸our\n$_header$_delimiter$_row1$_row2';
        final (text, caret) = wi334Parse(refilled);
        wi262Controller(tester).value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: caret),
        );
        await settleMobile(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await wi334Tap(tester, wi334InsertTableKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(stop(), isEmpty, reason: 'no value change');
        expect(wi262Controller(tester).text, text);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refill that left no caret Insert table in the sheet opens no dialog',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // The table is at the start, so a caret clamped to 0 would still be
        // in it: only the invalid selection itself stops the dialog.
        const refilled = '$_header$_delimiter$_row1${_row2}More\n';
        wi262Controller(tester).value = const TextEditingValue(
          text: refilled,
          selection: TextSelection.collapsed(offset: -1),
        );
        await settleMobile(tester);

        await wi334Tap(tester, wi334InsertTableKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi262Controller(tester).text, refilled);
      },
      variant: _ios,
    );
  });

  group('AC1 and AC2 a range selection', () {
    testWidgets(
      'a range selection takes the cell at its extent for the button and the sheet',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _bodyCell);
        await _showTableButton(tester);
        final (text, _) = wi334Parse(_bodyCell);
        // From the header's Title cell (base) to row 2's Status cell (extent).
        final base = text.indexOf('Title') + 1;
        final extent = text.indexOf('Queued') + 2;
        wi262Controller(tester).selection = TextSelection(
          baseOffset: base,
          extentOffset: extent,
        );
        await tester.pump();
        await tester.pump();
        expect(_tableNode(tester).label, 'Table actions');

        await wi333TapTable(tester);
        await wi334KeyboardDrops(tester);

        expect(_captionLines(tester), ['Table', 'Row 2, Status column']);
        expect(_enabled(tester, wi334DeleteRowKey), isTrue, reason: 'row 2');
        await wi334Tap(tester, wi334DeleteRowKey);
        final (_, caret) = wi334Parse(_bodyCell);
        final expected = applyTableAction(
          text,
          target: caret,
          action: TableAction.deleteRow,
        )!;
        expect(
          wi262Controller(tester).text,
          text.replaceRange(expected.start, expected.end, expected.replacement),
          reason: 'row 2 (the extent) was deleted',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'a range selection with its extent outside the table reads Insert table',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _bodyCell);
        await _showTableButton(tester);
        final (text, _) = wi334Parse(_bodyCell);
        // From row 2's Status cell (base) to the line after the table.
        wi262Controller(tester).selection = TextSelection(
          baseOffset: text.indexOf('Queued') + 2,
          extentOffset: text.indexOf('After') + 2,
        );
        await tester.pump();
        await tester.pump();

        expect(_tableNode(tester).label, 'Insert table');
        expect(_faceFill(tester), isNot(OmColors.surface5));
        await wi333TapTable(tester);
        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
        expect(_sheet(), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC3 the sheet drawn as M7', () {
    testWidgets(
      'the sheet draws three surface4 r14 groups on the scrim with its separators and the selected Align segment as M7',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        final scrim = tester.widget<ModalBarrier>(
          find.byType(ModalBarrier).last,
        );
        expect(scrim.color, const Color(0x8C000000), reason: 'scrim');
        expect(scrim.dismissible, isTrue, reason: 'a scrim tap closes it');

        final groups = tester
            .widgetList<Material>(_inSheet(find.byType(Material)))
            .where((m) => m.color == OmColors.surface4)
            .toList();
        expect(groups, hasLength(3), reason: 'main, Insert table, Cancel');
        for (final group in groups) {
          expect(
            group.shape,
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          );
          expect(group.clipBehavior, Clip.antiAlias);
        }

        final separator = const Color(0xFFFFFCF0).withAlpha(20);
        final separators = _inSheet(
          find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == separator,
          ),
        );
        // ROWS, COLUMNS and ALIGN COLUMN headers, and four rows under one.
        expect(separators, findsNWidgets(7), reason: 'alpha 20 separators');
        for (final element in separators.evaluate()) {
          expect((element.renderObject! as RenderBox).size.height, 1);
        }

        final track = find.ancestor(
          of: find.byKey(wi334AlignLeftKey),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                (w.decoration as BoxDecoration?)?.color == OmColors.surface3,
          ),
        );
        expect(track, findsOneWidget, reason: 'surface3 track');
        expect(
          (tester.widget<Container>(track).decoration! as BoxDecoration)
              .borderRadius,
          BorderRadius.circular(9),
        );
        expect(
          tester.getRect(track).height,
          closeTo(40, 0.5),
          reason: '36 high segments in a 40 track',
        );
        expect(
          tester.getRect(find.byKey(wi334AlignLeftKey)).height,
          closeTo(36, 0.5),
        );

        // Left is selected (no alignment): r7 surface5 with a shadow.
        final on = wi333Decoration(tester, find.byKey(wi334AlignLeftKey))!;
        expect(on.borderRadius, BorderRadius.circular(7));
        expect(on.boxShadow, hasLength(1));
        expect(on.boxShadow!.single.color, const Color(0x66000000));
        expect(on.boxShadow!.single.offset, const Offset(0, 1));
        expect(on.boxShadow!.single.blurRadius, 3);
        for (final key in [wi334AlignCenterKey, wi334AlignRightKey]) {
          final off = wi333Decoration(tester, find.byKey(key))!;
          expect(off.borderRadius, BorderRadius.circular(7), reason: '$key');
          expect(off.boxShadow ?? const [], isEmpty, reason: '$key no shadow');
          expect(off.color, isNull, reason: '$key no fill');
        }
        final iconSizes = [
          for (final key in [
            wi334AlignLeftKey,
            wi334AlignCenterKey,
            wi334AlignRightKey,
          ])
            tester
                .widget<Icon>(
                  find.descendant(
                    of: find.byKey(key),
                    matching: find.byType(Icon),
                  ),
                )
                .size,
        ];
        expect(iconSizes, [16, 16, 16]);
        expect(
          _labelStyle(tester, wi334AlignLeftKey, 'Left').fontSize,
          15,
          reason: 'segment label 15',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the caption section headers and rows keep the M7 spacing and item geometry',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        Rect r(Finder f) => tester.getRect(f);
        Finder under(Key key, Finder f) =>
            find.descendant(of: find.byKey(key), matching: f);
        final sheet = r(_sheet());
        final title = r(_inSheet(find.text('Table')));
        final cell = r(_inSheet(find.text('Row 2, Status column')));
        final rows = r(_inSheet(find.text('ROWS')));
        final columns = r(_inSheet(find.text('COLUMNS')));
        final align = r(_inSheet(find.text('ALIGN COLUMN')));
        final addAbove = r(find.byKey(wi334AddRowAboveKey));
        final deleteRow = r(find.byKey(wi334DeleteRowKey));
        final addLeft = r(find.byKey(wi334AddColumnLeftKey));
        final deleteColumn = r(find.byKey(wi334DeleteColumnKey));
        final segment = r(find.byKey(wi334AlignLeftKey));
        final insert = r(find.byKey(wi334InsertTableKey));

        expect(title.top - sheet.top, closeTo(12, 1), reason: 'caption top 12');
        expect(cell.top - title.bottom, closeTo(2, 1), reason: 'caption gap');
        expect(title.center.dx, closeTo(195, 1), reason: 'centred');
        expect(cell.center.dx, closeTo(195, 1), reason: 'centred');
        expect(rows.top - cell.bottom, closeTo(25, 1), reason: '10 + 1 + 14');
        expect(rows.left, closeTo(8 + 16, 1), reason: 'eyebrow inset 16');
        expect(addAbove.top - rows.bottom, closeTo(6, 1), reason: 'under 6');
        expect(columns.top - deleteRow.bottom, closeTo(15, 1), reason: '1+14');
        expect(addLeft.top - columns.bottom, closeTo(6, 1));
        expect(align.top - deleteColumn.bottom, closeTo(15, 1), reason: '1+14');
        expect(segment.top - align.bottom, closeTo(6 + 2 + 2, 1));
        expect(
          insert.top - 8 - segment.bottom,
          closeTo(2 + 12, 1),
          reason: 'track pad 2, group pad 12',
        );
        for (final (key, label, _) in wi334Actions.take(6)) {
          final icon = under(key, find.byType(Icon));
          final text = under(key, find.text(label));
          expect(tester.widget<Icon>(icon).size, 22, reason: '$label icon 22');
          expect(r(icon).left, closeTo(8 + 16, 1), reason: '$label inset 16');
          expect(
            r(text).left - r(icon).right,
            closeTo(10, 1),
            reason: '$label 10 from its icon',
          );
          expect(r(text).center.dy, closeTo(r(icon).center.dy, 1.5));
        }
        final insertIcon = under(wi334InsertTableKey, find.byType(Icon));
        final insertText = under(
          wi334InsertTableKey,
          find.text('Insert table…'),
        );
        expect(tester.widget<Icon>(insertIcon).size, 22);
        expect(
          r(insertText).left - r(insertIcon).right,
          closeTo(10, 1),
          reason: 'Insert table 10 from its icon',
        );
        expect(
          (r(insertIcon).left + r(insertText).right) / 2,
          closeTo(195, 1.5),
          reason: 'icon and label centred together',
        );
        expect(
          r(under(wi334CancelKey, find.text('Cancel'))).center.dx,
          closeTo(195, 1),
          reason: 'centred',
        );
        expect(
          under(wi334CancelKey, find.byType(Icon)),
          findsNothing,
          reason: 'Cancel has no icon',
        );
      },
      variant: _ios,
    );

    testWidgets('on an iPad the sheet is 480 wide and centred on the bottom', (
      tester,
    ) async {
      await wi334EditorWith(tester, _bodyCell, size: MobileSize.iPad);
      await wi334OpenSheet(tester);

      final sheet = tester.getRect(_sheet());
      expect(sheet.width, closeTo(480, 0.5));
      expect(sheet.center.dx, closeTo(590, 0.5));
      expect(sheet.bottom, closeTo(820, 0.5));
    }, variant: _ios);

    for (final (name, viewPadding) in [
      (
        'on a short screen the main group scrolls between the safe area padding top and bottom',
        false,
      ),
      (
        'on a short screen the main group scrolls between the view padding top and bottom',
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);

        const inset = FakeViewPadding(top: 47, bottom: 34);
        if (viewPadding) {
          tester.view.viewPadding = inset;
        } else {
          tester.view.padding = inset;
        }
        tester.view.physicalSize = const Size(390, 420);
        await settleMobile(tester);

        expect(tester.takeException(), isNull, reason: 'no overflow');
        final sheet = tester.getRect(_sheet());
        expect(sheet.top, closeTo(47 + 8, 0.5), reason: '8 under the top');
        expect(sheet.bottom, closeTo(420 - 34, 0.5), reason: 'above bottom');
        expect(
          tester.getRect(find.byKey(wi334CancelKey)).bottom,
          closeTo(420 - 34, 0.5),
        );
        expect(
          _inSheet(find.byType(SingleChildScrollView)),
          findsOneWidget,
          reason: 'the main group scrolls',
        );
        final rowsBefore = tester.getRect(_inSheet(find.text('ROWS'))).top;
        await tester.drag(
          _inSheet(find.byType(SingleChildScrollView)),
          const Offset(0, -120),
        );
        await tester.pump();
        expect(
          tester.getRect(_inSheet(find.text('ROWS'))).top,
          lessThan(rowsBefore - 50),
          reason: 'scrolled',
        );
        expect(
          tester.getRect(find.byKey(wi334CancelKey)).bottom,
          closeTo(420 - 34, 0.5),
          reason: 'Cancel stays put',
        );
      }, variant: _ios);
    }
  });

  group('AC5 and AC6 pinned contracts of the sheet', () {
    testWidgets(
      'two VoiceOver taps on the Table button in one frame open one sheet',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await wi334EditorWith(tester, _bodyCell);
        await wi333SettleNudge(tester);
        final node = tester.getSemantics(find.byKey(wi333TableKey));

        // Both actions land before a frame: the second finds the first
        // sheet still opening, with nothing yet on screen to stop it.
        node.owner!.performAction(node.id, SemanticsAction.tap);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);

        expect(
          find.byKey(wi334SheetKey),
          findsOneWidget,
          reason: 'one sheet, not one on top of the other',
        );
        await wi334KeyboardDrops(tester);
        await tester.tap(shown(find.byKey(wi334CancelKey)));
        await settleMobile(tester);
        expect(
          find.byKey(wi334SheetKey),
          findsNothing,
          reason: 'one Cancel closes the only sheet',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    for (final (name, key) in [
      (
        'two taps on Add Row Below in the same frame give one action',
        wi334AddRowBelowKey,
      ),
      (
        'two taps on Delete Column in the same frame give one action',
        wi334DeleteColumnKey,
      ),
      (
        'two taps on Align Center in the same frame give one action',
        wi334AlignCenterKey,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        final stop = wi334RecordValues(wi262Controller(tester));
        // Both activations land before a frame.

        await _activateTwice(tester, key);
        await settleMobile(tester);

        expect(stop(), hasLength(1), reason: 'one value change');
        final action = wi334Actions.firstWhere((a) => a.$1 == key).$3;
        expect(wi334Field(tester), wi334Applied(_bodyCell, action));
        expect(
          find.byKey(mobileEditorFieldKey),
          findsOneWidget,
          reason: 'page',
        );
        expect(_sheet(), findsNothing);
      }, variant: _ios);
    }

    testWidgets('two taps on Insert table in the same frame open one dialog', (
      tester,
    ) async {
      await wi334EditorWith(tester, _bodyCell);
      await wi334OpenSheet(tester);
      // Both activations land before a frame.

      await _activateTwice(tester, wi334InsertTableKey);
      await settleMobile(tester);

      expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
      await wi334Tap(tester, mobileInsertTableCancelKey);
      expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
      expect(find.byKey(mobileEditorFieldKey), findsOneWidget, reason: 'page');
    }, variant: _ios);

    testWidgets(
      'two taps on Cancel in the same frame close the sheet and nothing else',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // Both activations land before a frame.

        await _activateTwice(tester, wi334CancelKey);
        await settleMobile(tester);

        expect(_sheet(), findsNothing);
        expect(
          find.byKey(mobileEditorFieldKey),
          findsOneWidget,
          reason: 'page',
        );
        expect(wi334Field(tester), _bodyCell);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refill that left no caret the action changes nothing and closes the sheet',
      (tester) async {
        await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        // The refilled text starts with the table: a caret clamped to 0
        // would be on the header line, where Add Row Below is enabled.
        const refilled = '$_header$_delimiter$_row1${_row2}More\n';
        wi262Controller(tester).value = const TextEditingValue(
          text: refilled,
          selection: TextSelection.collapsed(offset: -1),
        );
        await settleMobile(tester);
        final stop = wi334RecordValues(wi262Controller(tester));

        await wi334Tap(tester, wi334AddRowBelowKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(
          [for (final v in stop()) v.text],
          everyElement(refilled),
          reason: 'the text is never written',
        );
        expect(wi262Controller(tester).text, refilled);
      },
      variant: _ios,
    );

    testWidgets(
      'on a read only note the Table button in a table opens no sheet and no dialog',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);

        await wi333TapTable(tester);

        expect(_sheet(), findsNothing);
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'Insert table in the sheet opens no dialog when the note became read only while it was up',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);

        await wi334Tap(tester, wi334InsertTableKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi262Controller(tester).text, wi334Parse(_bodyCell).$1);
      },
      variant: _ios,
    );

    testWidgets(
      'Insert table in the sheet opens no dialog when another note opened while it was up',
      (tester) async {
        final rig = await wi334EditorWith(tester, _bodyCell);
        await wi334OpenSheet(tester);
        rig
            .read(editorControllerProvider.notifier)
            .loadNote(
              Note(
                id: wi261TopicNote,
                title: wi261TopicTitle,
                contentMd: wi261TopicBody,
                frontmatter: '{"role":"topic"}',
                version: 1,
                createdAt: 1794000000000,
                updatedAt: 1795000000000,
                tags: const [],
              ),
            );
        await settleMobile(tester);

        await wi334Tap(tester, wi334InsertTableKey);

        expect(_sheet(), findsNothing, reason: 'closed');
        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
      },
      variant: _ios,
    );
  });
}
