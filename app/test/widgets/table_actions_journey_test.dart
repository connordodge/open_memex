// WI #332 (Spec #327 Testing Strategy, robot journeys; TD7 Keys): the
// desktop table journey, by Keys only, over the real app and note editor
// (`wi331_insert_table.dart` over `wi146_attach_harness.dart`):
// Command palette -> Insert table -> Insert -> type a header name -> right
// click that cell -> Table -> Add Row Below -> type into the new row; the
// note saves the table. Expected text and carets come from #328's writer.
// Text is invented (public repo). Helpers carry the `_w332` prefix.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/table_edits.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';

import '../support/app_harness.dart' show pumpFrames;
import '../support/editor_rows_probe.dart';
import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';
import '../support/segment_editing_finder.dart';
import '../support/table_harness.dart' show expectTableRevealed;
import '../support/wi146_attach_harness.dart';
import '../support/wi331_insert_table.dart';

const _w332PaletteRow = Key('palette-row-command-insertTable');
const _w332TableItem = Key('editor-menu-table');
const _w332AddRowBelow = Key('editor-menu-table-add-row-below');

/// The desktop table journey's robot: every step by Key, through the app.
class _W332JourneyRobot {
  _W332JourneyRobot(this.r);

  final Wi146Harness r;

  WidgetTester get tester => r.tester;

  String get text => segmentEditingAt(tester, 0).text;

  TextSelection get selection => segmentEditingAt(tester, 0).selection;

  Future<void> insertTableFromPalette() async {
    await r.openPalette();
    await r.typePalette('table');
    expect(find.byKey(_w332PaletteRow), findsOneWidget, reason: 'listed');
    await tester.tap(find.byKey(_w332PaletteRow));
    await pumpFrames(tester);
    expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog shows');
    await wi331PressInsert(tester);
    expect(find.byKey(wi331Dialog), findsNothing, reason: 'dialog closed');
  }

  Future<void> type(String chars) async {
    await r.robot.typeChars(chars);
    await tester.pump(const Duration(seconds: 1));
  }

  /// A right click on the glyph at segment [offset] (the left quarter).
  Future<void> rightClickAt(int offset) async {
    final boxes =
        rowsHostOf(tester).lineBoxes() ??
        (throw TestFailure('segment 0 is not laid out'));
    final rects = boxes.boxesFor(TextRange(start: offset, end: offset + 1));
    expect(rects, isNotEmpty, reason: 'a glyph at $offset');
    final at = boxes.box.localToGlobal(
      Offset(rects.first.left + 1, rects.first.center.dy),
    );
    final mouse = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pump();
    await mouse.up();
    await tester.pump();
    await mouse.removePointer();
    await pumpFrames(tester);
    expect(find.byType(EditorContextMenu), findsOneWidget, reason: 'menu');
  }

  Future<void> chooseAddRowBelow() async {
    for (final key in [_w332TableItem, _w332AddRowBelow]) {
      final f = find.descendant(
        of: find.byType(EditorContextMenu),
        matching: find.byKey(key),
      );
      expect(f, findsOneWidget, reason: '$key shows');
      await tester.tap(f);
      await tester.pump();
      await tester.pump();
    }
    await pumpFrames(tester);
    expect(find.byType(EditorContextMenu), findsNothing, reason: 'closed');
  }
}

void main() {
  holdFontFetches();

  testWidgets(
    'palette Insert table then type then right click Add Row Below then type writes and saves the table',
    (tester) async {
      MacClipboard.install(tester, initial: 'clip');
      final r = await wi331Pump(tester);
      final j = _W332JourneyRobot(r);
      await r.caretAfter('Review the draft');

      // Palette -> dialog -> Insert: D11 goes in after the caret line.
      await j.insertTableFromPalette();
      final inserted = wi331Expected(wi146Example, 0);
      expect(j.text, inserted.body);
      expect(j.selection, TextSelection.collapsed(offset: inserted.caret));

      // Type a header name into the first header cell.
      await j.type('Item');
      final named = inserted.body.replaceRange(
        inserted.caret,
        inserted.caret,
        'Item',
      );
      expect(j.text, named);

      // Right click the header name (on the revealed table) -> Add Row
      // Below: the first body row, caret in its first cell.
      await j.rightClickAt(inserted.caret + 1);
      final target = j.selection.extentOffset;
      expect(tableTargetAt(named, target)?.cell, const TableCellRef(0, 0));
      await j.chooseAddRowBelow();
      final edit = applyTableAction(
        named,
        target: target,
        action: TableAction.addRowBelow,
      );
      expect(edit, isNotNull);
      final added = named.replaceRange(edit!.start, edit.end, edit.replacement);
      expect(j.text, added);
      expect(j.selection, TextSelection.collapsed(offset: edit.caret));
      expect(edit.caretCell, const TableCellRef(1, 0));
      expectTableRevealed(0, wi331RowAt(tester, edit.caret));

      // Type into the new row.
      await j.type('Milk');
      final typed = added.replaceRange(edit.caret, edit.caret, 'Milk');
      expect(j.text, typed);
      expect(r.body, typed);

      await r.robot.waitForSave();
      expect(r.robot.updates, isNotEmpty, reason: 'the note saved');
      expect(r.robot.updates.last.stdinBody, startsWith(typed));
    },
    variant: macOnly,
  );
}
