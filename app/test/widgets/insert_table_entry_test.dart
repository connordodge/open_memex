// WI #331 (Spec #327 R7, R8, R10-R12, R18, TD2, TD5; boards D1, D2, D11):
// the `Insert table…` palette command and note menu item, and what Insert
// writes through the editor's insert seam, over the real app and note
// editor in live preview and Source mode (`wi331_insert_table.dart`).
//
// The expected text, placement and caret come from #328's
// `planTableInsert` (it owns them); D11's literal text pins the default.
// One undo step is checked with Cmd+Z, the reveal with `table_harness.dart`'s
// `expectTableRevealed`.
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/segments.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart'
    show PaletteGroupKind;
import 'package:open_memex_app/src/graph/graph_scope.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/command_palette/palette_row.dart';

import '../support/app_harness.dart' show pumpFrames;
import '../support/editor_rows_probe.dart';
import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';
import '../support/segment_editing_finder.dart';
import '../support/table_harness.dart' show expectTableRevealed;
import '../support/wi146_attach_harness.dart';
import '../support/wi331_insert_table.dart';

/// The palette's Attach file row.
const _wi331AttachRow = Key('palette-row-command-attachFile');

/// An icon [icon] inside [of].
Finder _wi331Icon(Finder of, IconData icon) => find.descendant(
  of: of,
  matching: find.byWidgetPredicate((w) => w is Icon && w.icon == icon),
);

/// Opens the palette, types `table` and chooses the Insert table row.
Future<void> _wi331FromPalette(Wi146Harness r) async {
  await r.openPalette();
  await r.typePalette('table');
  expect(find.byKey(wi331PaletteRow), findsOneWidget, reason: 'listed');
  await r.tester.tap(find.byKey(wi331PaletteRow));
  await pumpFrames(r.tester);
  expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog shows');
}

/// Opens the note menu and chooses Insert table.
Future<void> _wi331FromMenu(Wi146Harness r) async {
  await r.openMenu();
  expect(find.byKey(wi331MenuItem), findsOneWidget, reason: 'offered');
  await r.tester.tap(find.byKey(wi331MenuItem));
  await pumpFrames(r.tester);
  expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog shows');
}

/// Whether the palette lists [row] for [query] (and closes it again).
Future<bool> _wi331Listed(Wi146Harness r, Key row, String query) async {
  await r.openPalette();
  await r.typePalette(query);
  final listed = find.byKey(row).evaluate().isNotEmpty;
  r.closePalette();
  await pumpFrames(r.tester);
  return listed;
}

/// Leaves the note: the active tab shows the vault graph instead.
Future<void> _wi331ShowGraph(Wi146Harness r) async {
  r.h.read(tabsProvider.notifier).navigate(GraphTab(const GraphScope.vault()));
  await pumpFrames(r.tester);
}

/// Expects the live preview caret at segment offset [caret], in the focused
/// row holding it, which is a revealed table row with editor focus.
void _wi331ExpectCaretInRevealedTable(WidgetTester tester, int caret) {
  final selection = segmentEditingAt(tester, 0).selection;
  expect(selection, TextSelection.collapsed(offset: caret), reason: 'caret');
  final row = wi331RowAt(tester, caret);
  final host = rowsHostOf(tester);
  expect(host.rowSpec(row)!.kind, RowKind.table, reason: 'a table row');
  expect(host.focusedRow, row, reason: 'the table row has focus');
  expect(
    wi331FocusIn(textSegmentKey(0)),
    isTrue,
    reason: 'focus is back in the editor',
  );
  expectTableRevealed(0, row);
}

/// The Source field's editable text.
EditableText _wi331SourceField(WidgetTester tester, Wi146Harness r) =>
    tester.widget<EditableText>(
      find.descendant(
        of: r.robot.sourceBody,
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    );

void main() {
  holdFontFetches();

  group('the palette command (AC1)', () {
    testWidgets(
      'typing table lists Insert table with the table icon as the only command and the preview shows its description',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.openPalette();
        await r.typePalette('table');

        final row = find.byKey(wi331PaletteRow);
        expect(row, findsOneWidget);
        expect(
          find.descendant(
            of: row,
            matching: find.text(wi331Label, findRichText: true),
          ),
          findsWidgets,
        );
        expect(_wi331Icon(row, LucideIcons.table2), findsOneWidget);
        expect(find.text('COMMANDS · 1'), findsOneWidget);
        final header = tester.getRect(
          find.byKey(PaletteKeys.group(PaletteGroupKind.commands)),
        );
        expect(
          tester.getRect(row).top,
          greaterThanOrEqualTo(header.bottom - 0.5),
        );

        await tester.pump(const Duration(milliseconds: 200));
        await pumpFrames(tester);
        expect(
          find.descendant(
            of: find.byKey(PaletteKeys.preview),
            matching: find.text(wi331Description, findRichText: true),
          ),
          findsOneWidget,
        );
        r.closePalette();
        await pumpFrames(tester);
      },
    );

    testWidgets(
      'the palette lists Insert table exactly while it lists Attach file',
      (tester) async {
        final r = await wi331Pump(tester);
        expect(await _wi331Listed(r, wi331PaletteRow, 'table'), isTrue);
        expect(
          await _wi331Listed(r, _wi331AttachRow, 'attach'),
          isTrue,
          reason: 'control: Attach file is listed over the open note',
        );

        r.h.read(wi146WritableProvider.notifier).state = false;
        await pumpFrames(tester);
        expect(
          await _wi331Listed(r, _wi331AttachRow, 'attach'),
          isFalse,
          reason: 'control: Attach file is gone on a read-only vault',
        );
        expect(
          await _wi331Listed(r, wi331PaletteRow, 'table'),
          isFalse,
          reason: 'read-only vault',
        );
        expect(await _wi331Listed(r, wi331PaletteRow, ''), isFalse);

        r.h.read(wi146WritableProvider.notifier).state = true;
        await pumpFrames(tester);
        expect(await _wi331Listed(r, wi331PaletteRow, 'table'), isTrue);

        await _wi331ShowGraph(r);
        expect(
          await _wi331Listed(r, _wi331AttachRow, 'attach'),
          isFalse,
          reason: 'control: Attach file is gone with no note open',
        );
        expect(
          await _wi331Listed(r, wi331PaletteRow, 'table'),
          isFalse,
          reason: 'no note open',
        );
      },
    );

    testWidgets('choosing Insert table in the palette opens the dialog', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await _wi331FromPalette(r);
      expect(find.byKey(const Key('command-palette')), findsNothing);
      expect(wi331Value(tester, wi331Columns), '3');
      expect(r.body, wi146Example, reason: 'opening changes nothing');
    });
  });

  group('the note menu item (AC2)', () {
    testWidgets(
      'the note menu shows Insert table right after Attach file with the table icon',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.openMenu();

        final keys = [
          for (final e
              in find
                  .descendant(
                    of: find.byKey(wi146MenuKey),
                    matching: find.byType(MenuItemButton),
                  )
                  .evaluate())
            e.widget.key,
        ];
        expect(keys.first, wi146MenuItemKey, reason: 'Attach file first');
        expect(keys.indexOf(wi331MenuItem), 1, reason: 'right after it');
        final item = find.byKey(wi331MenuItem);
        expect(tester.widget(item), isA<MenuItemButton>());
        expect(
          find.descendant(
            of: item,
            matching: find.text(wi331Label, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(_wi331Icon(item, LucideIcons.table2), findsOneWidget);
        expect(
          tester.widget<Icon>(_wi331Icon(item, LucideIcons.table2)).size,
          14,
        );
      },
    );

    testWidgets(
      'the note menu leaves out Insert table when the vault cannot be written',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.openMenu();
        expect(find.byKey(wi331MenuItem), findsOneWidget, reason: 'control');
        await tester.tapAt(const Offset(1590, 990));
        await pumpFrames(tester);

        r.h.read(wi146WritableProvider.notifier).state = false;
        await pumpFrames(tester);
        await r.openMenu();
        expect(find.byKey(wi146MenuItemKey), findsNothing, reason: 'control');
        expect(find.byKey(wi331MenuItem), findsNothing);
        expect(find.text(wi331Label), findsNothing);
      },
    );

    testWidgets('choosing Insert table in the note menu opens the dialog', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await _wi331FromMenu(r);
      expect(find.byKey(wi146MenuKey), findsNothing, reason: 'menu closed');
      expect(r.body, wi146Example);
    });
  });

  group('Insert in live preview (AC10)', () {
    testWidgets(
      'Insert from the palette in live preview writes the D11 table after the caret line as one edit',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromPalette(r);
        r.bodyChanges.clear();

        await wi331PressInsert(tester);

        final want = wi331Expected(wi146Example, 0);
        expect(want.body, 'Review the draft\n\n$wi331D11\n\nNext steps');
        expect(find.byKey(wi331Dialog), findsNothing);
        expect(r.body, want.body);
        expect(segmentEditingAt(tester, 0).text, want.body);
        expect(r.bodyChanges, [want.body], reason: 'one edit');
      },
    );

    testWidgets(
      'after Insert in live preview the caret is in the first header cell with focus in the editor and the table revealed',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromPalette(r);

        await wi331PressInsert(tester);

        final want = wi331Expected(wi146Example, 0);
        expect(r.body, want.body);
        expect(want.caret, want.tableStart + 2, reason: 'after the first |');
        _wi331ExpectCaretInRevealedTable(tester, want.caret);
      },
      variant: macOnly,
    );

    testWidgets('with Headers names the caret goes to the first body cell', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await r.caretAfter('Review the draft');
      await _wi331FromMenu(r);
      await wi331Type(tester, wi331Headers, 'Title, Author, Status');

      await wi331PressInsert(tester);

      final want = wi331Expected(
        wi146Example,
        0,
        headers: ['Title', 'Author', 'Status'],
      );
      expect(
        want.body,
        'Review the draft\n\n'
        '| Title | Author | Status |\n'
        '| ----- | ------ | ------ |\n'
        '|       |        |        |\n'
        '|       |        |        |\n\n'
        'Next steps',
      );
      expect(r.body, want.body);
      _wi331ExpectCaretInRevealedTable(tester, want.caret);
    }, variant: macOnly);

    testWidgets('one Cmd Z removes the inserted table in live preview', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await r.caretAfter('Review the draft');
      await _wi331FromPalette(r);
      await wi331PressInsert(tester);
      expect(r.body, wi331Expected(wi146Example, 0).body);

      rowsHostOf(tester).widget.focusNode.requestFocus();
      await tester.pump(const Duration(seconds: 1));
      await tester.macCmdChord(LogicalKeyboardKey.keyZ);
      await pumpFrames(tester);
      expect(segmentEditingAt(tester, 0).text, wi146Example);
      expect(r.body, wi146Example, reason: 'one undo removes the table');
    }, variant: macOnly);

    testWidgets('Insert uses the caret line at the moment Insert is pressed', (
      tester,
    ) async {
      const body = 'Alpha\nBeta\nGamma';
      final r = await wi331Pump(tester, body: body);
      await r.caretAfter('Alpha');
      await _wi331FromPalette(r);

      // The caret moves to Gamma while the dialog is open.
      rowsHostOf(tester)
          .select(TextSelection.collapsed(offset: body.indexOf('Gamma') + 2));
      await pumpFrames(tester);
      await wi331PressInsert(tester);

      final want = wi331Expected(body, 2);
      expect(want.body, 'Alpha\nBeta\nGamma\n\n$wi331D11');
      expect(r.body, want.body);
    }, variant: macOnly);

    testWidgets(
      'click a revealed table row after Insert and the caret lands where clicked',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromPalette(r);
        await wi331PressInsert(tester);
        final want = wi331Expected(wi146Example, 0);
        _wi331ExpectCaretInRevealedTable(tester, want.caret);
        await tester.pump(
          kDoubleTapTimeout + const Duration(milliseconds: 200),
        );

        final row = wi331RowAt(tester, want.caret);
        final spec = rowsHostOf(tester).rowSpec(row)!;
        // Inside the second body line's first cell (row text offsets).
        final lines = wi331D11.split('\n');
        final target =
            lines[0].length + 1 + lines[1].length + 1 + lines[2].length + 1 + 3;
        final boxes = rowBoxesOf(tester, 0, row);
        final at = boxes.box.localToGlobal(boxes.caretRect(target).center);
        final mouse = await tester.startGesture(
          at,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await mouse.up();
        await pumpFrames(tester);

        _wi331ExpectCaretInRevealedTable(tester, spec.textStart + target);
      },
      variant: macOnly,
    );
  });

  group('Insert in Source mode (AC11)', () {
    testWidgets(
      'Insert in Source mode writes the same table with the same caret and reports the content',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.sourceCaret(3);
        await wi331ShowDialog(r);
        r.bodyChanges.clear();

        await wi331PressInsert(tester);

        final want = wi331Expected(wi146Example, 0);
        expect(find.byKey(wi331Dialog), findsNothing);
        expect(r.robot.sourceText, want.body);
        expect(r.body, want.body, reason: 'onContentChanged reached the note');
        expect(r.bodyChanges, [want.body], reason: 'reported once');
        expect(
          r.sourceController.selection,
          TextSelection.collapsed(offset: want.caret),
        );
        expect(
          _wi331SourceField(tester, r).focusNode.hasPrimaryFocus,
          isTrue,
          reason: 'focus is back in the Source field',
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'with Headers names in Source mode the caret goes to the first body cell',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.sourceCaret(3);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Headers, 'Name, Qty');

        await wi331PressInsert(tester);

        final want = wi331Expected(
          wi146Example,
          0,
          columns: 2,
          headers: ['Name', 'Qty'],
        );
        expect(r.robot.sourceText, want.body);
        expect(
          r.sourceController.selection,
          TextSelection.collapsed(offset: want.caret),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'Insert in Source mode opened from the note menu with no prior focus puts focus and the caret in the table',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.robot.toggleSource();
        expect(r.robot.sourceSurface, findsOneWidget);
        expect(
          _wi331SourceField(tester, r).focusNode.hasFocus,
          isFalse,
          reason: 'the Source field has not been focused',
        );
        await _wi331FromMenu(r);
        r.bodyChanges.clear();

        await wi331PressInsert(tester);

        final want = wi331Expected(wi146Example, null);
        expect(r.robot.sourceText, want.body);
        expect(r.bodyChanges, [want.body], reason: 'reported once');
        expect(
          r.sourceController.selection,
          TextSelection.collapsed(offset: want.caret),
        );
        expect(
          _wi331SourceField(tester, r).focusNode.hasPrimaryFocus,
          isTrue,
          reason: 'Insert puts focus in the Source field',
        );
      },
      variant: macOnly,
    );

    testWidgets('one Cmd Z removes the inserted table in Source mode', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await r.sourceCaret(3);
      await tester.pump(const Duration(milliseconds: 600));
      await wi331ShowDialog(r);
      await wi331PressInsert(tester);
      expect(r.robot.sourceText, wi331Expected(wi146Example, 0).body);

      await tester.showKeyboard(r.robot.sourceBody);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.macCmdChord(LogicalKeyboardKey.keyZ);
      await pumpFrames(tester);
      expect(r.robot.sourceText, wi146Example, reason: 'one undo step');
      expect(r.body, wi146Example);
    }, variant: macOnly);

    testWidgets('Insert in Source mode never replaces the selected text', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await r.sourceCaret(0);
      r.sourceController.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 6,
      );
      await tester.pump();
      await wi331ShowDialog(r);

      await wi331PressInsert(tester);

      final want = wi331Expected(wi146Example, 0);
      expect(r.robot.sourceText, want.body);
      expect(r.robot.sourceText, startsWith('Review the draft\n\n|'));
      expect(
        r.sourceController.selection,
        TextSelection.collapsed(offset: want.caret),
        reason: 'the selection collapses to the new caret',
      );
    }, variant: macOnly);
  });

  group('placement (AC12)', () {
    testWidgets(
      'with the caret inside a table the new table goes after that table',
      (tester) async {
        const body =
            'Intro\n\n| a   | b   |\n| --- | --- |\n| c   | d   |\n\nOutro';
        final r = await wi331Pump(tester, body: body);
        // The header line, the table's first: a placement after the caret
        // line, or inside the table, would differ from after the table.
        await r.caretAfter('| a');
        await wi331ShowDialog(r);

        await wi331PressInsert(tester);

        final want = wi331Expected(body, 2);
        expect(
          want.body,
          'Intro\n\n| a   | b   |\n| --- | --- |\n| c   | d   |\n\n'
          '$wi331D11\n\nOutro',
        );
        expect(r.body, want.body);
      },
      variant: macOnly,
    );

    testWidgets(
      'with the caret on a table delimiter line in Source mode the new table goes after that table',
      (tester) async {
        const body =
            'Intro\n\n| a   | b   |\n| --- | --- |\n| c   | d   |\n\nOutro';
        final r = await wi331Pump(tester, body: body);
        await r.sourceCaret(body.indexOf('| --- |') + 3);
        await wi331ShowDialog(r);

        await wi331PressInsert(tester);

        final want = wi331Expected(body, 3);
        expect(
          want.body,
          'Intro\n\n| a   | b   |\n| --- | --- |\n| c   | d   |\n\n'
          '$wi331D11\n\nOutro',
        );
        expect(r.robot.sourceText, want.body);
        expect(r.body, want.body);
      },
      variant: macOnly,
    );

    testWidgets(
      'with the caret on a footer line in Source mode the new table goes above the footer',
      (tester) async {
        const footer = '$topicsMarker\n[[Work~about]]\n';
        const body = 'Plan\n$footer';
        final r = await wi331Pump(tester, body: body);
        // Past the closing brackets: inside [[ the wikilink popover would open
        // above the dialog and eat the first Insert tap.
        await r.sourceCaret(
          body.indexOf('[[Work~about]]') + '[[Work~about]]'.length,
        );
        await wi331ShowDialog(r);

        await wi331PressInsert(tester);

        final want = wi331Expected(body, 2);
        expect(want.body, endsWith(footer));
        expect(want.body, startsWith('Plan\n\n$wi331D11'));
        expect(r.robot.sourceText, want.body);
        expect(r.body, want.body);
      },
      variant: macOnly,
    );

    testWidgets(
      'with no caret the new table goes at the end of the person section',
      (tester) async {
        final r = await wi331Pump(tester);
        expect(
          rowsHostOf(tester).focusedRow,
          isNull,
          reason: 'the plain note opens with no caret in its body',
        );
        await _wi331FromMenu(r);

        await wi331PressInsert(tester);

        final want = wi331Expected(wi146Example, null);
        expect(want.body, '$wi146Example\n\n$wi331D11');
        expect(r.body, want.body);
        // Nothing in the editor had focus before the dialog, so no route can
        // hand it back: Insert itself puts focus and the caret in the table.
        _wi331ExpectCaretInRevealedTable(tester, want.caret);
      },
      variant: macOnly,
    );
  });

  group('changes while the dialog is open (AC13)', () {
    testWidgets(
      'Insert after the note was closed changes nothing and closes the dialog',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromPalette(r);

        await _wi331ShowGraph(r);
        r.bodyChanges.clear();
        await wi331PressInsert(tester);

        expect(find.byKey(wi331Dialog), findsNothing, reason: 'closed');
        expect(r.bodyChanges, isEmpty);
        await tester.pump(const Duration(seconds: 3));
        expect(r.storedContent(wi146NoteId), wi146Example);
        r.h.read(tabsProvider.notifier).navigate(const NoteTab(wi146NoteId));
        await pumpFrames(tester);
        expect(r.body, wi146Example, reason: 'the note is unchanged');
      },
    );

    testWidgets(
      'Insert after another note was opened changes nothing and closes the dialog',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromPalette(r);

        r.h.read(tabsProvider.notifier).navigate(const NoteTab(wi146OtherId));
        await pumpFrames(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(r.body, wi146OtherBody, reason: 'the other note shows');
        r.bodyChanges.clear();

        await wi331PressInsert(tester);

        expect(find.byKey(wi331Dialog), findsNothing, reason: 'closed');
        expect(r.body, wi146OtherBody, reason: 'the other note is unchanged');
        expect(r.bodyChanges, isEmpty);
        await tester.pump(const Duration(seconds: 3));
        expect(r.storedContent(wi146OtherId), wi146OtherBody);
        expect(r.storedContent(wi146NoteId), wi146Example);
      },
    );

    testWidgets(
      'Insert after the vault became read only changes nothing and closes the dialog',
      (tester) async {
        final r = await wi331Pump(tester);
        await r.caretAfter('Review the draft');
        await _wi331FromMenu(r);

        r.h.read(wi146WritableProvider.notifier).state = false;
        await pumpFrames(tester);
        r.bodyChanges.clear();

        await wi331PressInsert(tester);

        expect(find.byKey(wi331Dialog), findsNothing, reason: 'closed');
        expect(r.body, wi146Example);
        expect(r.bodyChanges, isEmpty);
      },
    );
  });
}
