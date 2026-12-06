// WI #370 (B8, Spec #349 R84, R86; rulings D21, D23; design pack
// packs/370.md, boards X1 right column, C3, C4, C5): right-click a canvas row
// in the sidebar rail for `Rename…` and `Delete…`, the rename dialog, the
// delete confirm, and the stale, missing and older-server outcomes.
//
// Keys: canvas-row-menu, canvas-row-menu-rename, canvas-row-menu-delete,
// canvas-rename-dialog, canvas-rename-field, canvas-rename-error,
// canvas-rename-cancel, canvas-rename-confirm, canvas-delete-dialog,
// canvas-delete-cancel, canvas-delete-confirm.
//
// Pinned contracts (mutation-prone sites): the Rename enabled guard (trimmed
// text empty OR equal to the current title), Return renames, Esc cancels,
// Return and Esc both cancel the delete confirm, only ⌘⌫ (not a plain ⌫)
// deletes, the error-code mapping (title_conflict inline, version_conflict /
// not_found snackbar, method_not_allowed / no canvas_edits snackbar) and the
// canvas_edits short-circuit (0 calls).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/canvas_wi370.dart';

/// The color of the first Text under [finder] whose data is [text].
Color? _wi370TextColor(WidgetTester tester, Finder finder, String text) {
  final match = find.descendant(of: finder, matching: find.text(text));
  final element = match.evaluate().first;
  final widget = element.widget as Text;
  return widget.style?.color ??
      DefaultTextStyle.of(element).style.merge(widget.style).color;
}

void main() {
  group('row menu (AC 1, 17)', () {
    testWidgets(
      'right-clicking a canvas row opens the row menu at the pointer with Rename then Delete and opens no tab',
      (tester) async {
        final r = await pumpWi370(tester, tabs: const [NoteTab(W370.note)]);
        final tabsBefore = [...r.openTabs];
        final pointer = r.rowPoint(W370.q1);
        final row = tester.getRect(r.rowFinder(W370.q1));

        await r.rightClick(W370.q1, at: pointer);

        expect(r.menu, findsOneWidget);
        final menu = tester.getRect(r.menu);
        expect(menu.left, closeTo(pointer.dx, 1.0), reason: 'at the pointer x');
        expect(menu.top, closeTo(row.bottom + 6, 1.0), reason: '6 px under');
        expect(menu.width, closeTo(160, 1.0));
        expect(menu.height, closeTo(66, 1.0));

        final rename = find.descendant(
          of: r.menuRename,
          matching: find.text('Rename…'),
        );
        final delete = find.descendant(
          of: r.menuDelete,
          matching: find.text('Delete…'),
        );
        expect(find.descendant(of: r.menu, matching: rename), findsOneWidget);
        expect(find.descendant(of: r.menu, matching: delete), findsOneWidget);
        expect(
          tester.getCenter(rename).dy,
          lessThan(tester.getCenter(delete).dy),
          reason: 'Rename… then Delete…',
        );

        expect(r.tabs.followed, isEmpty, reason: 'a right click opens no tab');
        expect(r.tabs.navigated, isEmpty);
        expect(r.openTabs, tabsBefore);

        // Esc closes the menu; a left click still follows the canvas tab.
        await r.escape();
        expect(r.menu, findsNothing);
        await r.leftClick(W370.q1);
        expect(r.tabs.followed, [const CanvasTab(W370.q1)]);
        expect(r.menu, findsNothing);
      },
    );

    testWidgets(
      'the row menu draws Delete in the danger colour and Rename in fg0',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.weekly);
        expect(r.menuDelete, findsOneWidget);
        expect(r.menuRename, findsOneWidget);

        expect(
          _wi370TextColor(tester, r.menuDelete, 'Delete…'),
          OmColors.danger,
        );
        expect(_wi370TextColor(tester, r.menuRename, 'Rename…'), OmColors.fg0);
      },
    );

    testWidgets('the row menu flips left and up at the window edges', (
      tester,
    ) async {
      final r = await pumpWi370(
        tester,
        railAlignment: Alignment.bottomRight,
        tabs: const [NoteTab(W370.note)],
      );
      final row = tester.getRect(r.rowFinder(W370.reading));
      final pointer = Offset(row.right - 12, row.center.dy);

      await r.rightClick(W370.reading, at: pointer);

      expect(r.menu, findsOneWidget);
      final menu = tester.getRect(r.menu);
      expect(menu.right, lessThanOrEqualTo(800));
      expect(menu.bottom, lessThanOrEqualTo(600));
      expect(menu.right, closeTo(pointer.dx, 1.0), reason: 'flipped left');
      expect(menu.bottom, closeTo(row.top - 6, 1.0), reason: 'flipped up');
    });

    testWidgets(
      'only the right-clicked row takes the surface4 fill and accentSoft outline and it drops them when the menu closes',
      (tester) async {
        // Weekly review is the active canvas; Q1 plans is right-clicked;
        // Reading list is neither.
        final r = await pumpWi370(tester);
        final sizes = {
          for (final id in [W370.weekly, W370.q1, W370.reading])
            id: tester.getSize(r.rowFinder(id)),
        };
        final activeBefore = r.rowDecoration(W370.weekly);
        expect(activeBefore.color, OmColors.surface4);
        expect(Wi370Rig.outlines(activeBefore, OmColors.accentSoft), isFalse);

        await r.rightClick(W370.q1);
        expect(r.menu, findsOneWidget);

        final clicked = r.rowDecoration(W370.q1);
        expect(clicked.color, OmColors.surface4);
        expect(Wi370Rig.outlines(clicked, OmColors.accentSoft), isTrue);

        final active = r.rowDecoration(W370.weekly);
        expect(active.color, OmColors.surface4, reason: 'active unchanged');
        expect(Wi370Rig.outlines(active, OmColors.accentSoft), isFalse);

        final other = r.rowDecoration(W370.reading);
        expect(other.color, Colors.transparent, reason: 'plain row unchanged');
        expect(Wi370Rig.outlines(other, OmColors.accentSoft), isFalse);

        for (final e in sizes.entries) {
          expect(tester.getSize(r.rowFinder(e.key)), e.value, reason: e.key);
        }
        expect(tester.getSize(r.rail).height, 3 * 26.0);

        await r.escape();
        expect(r.menu, findsNothing);
        final after = r.rowDecoration(W370.q1);
        expect(after.color, isNot(OmColors.surface4));
        expect(Wi370Rig.outlines(after, OmColors.accentSoft), isFalse);
      },
    );
  });

  group('rename dialog (AC 2-8)', () {
    testWidgets(
      'Rename opens the rename dialog titled Rename canvas with the current title fully selected and Cancel and Rename buttons',
      (tester) async {
        final r = await pumpWi370(tester);

        await r.openRename(W370.weekly);

        expect(r.menu, findsNothing, reason: 'the menu closes');
        expect(r.renameDialog, findsOneWidget);
        expect(
          find.descendant(
            of: r.renameDialog,
            matching: find.text('Rename canvas'),
          ),
          findsOneWidget,
        );
        expect(r.fieldController.text, W370.weeklyTitle);
        expect(
          r.fieldController.selection,
          const TextSelection(baseOffset: 0, extentOffset: 13),
          reason: 'selected all',
        );
        expect(r.focusIsOn(r.renameField), isTrue, reason: 'field focused');
        expect(r.textUnder(r.renameCancel), 'Cancel');
        expect(r.textUnder(r.renameConfirm), 'Rename');
        expect(r.renameError, findsNothing);
      },
    );

    testWidgets(
      'Rename is disabled while the trimmed text is empty or equals the current title and enabled otherwise',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);

        // Unchanged title: neither a click nor Return renames.
        await r.tapKey(r.renameConfirm);
        await r.enter();
        expect(r.canvas.renames, isEmpty, reason: 'unchanged');
        expect(r.renameDialog, findsOneWidget);

        for (final text in ['', '   ', '  Weekly review  ']) {
          await r.type(text);
          await r.tapKey(r.renameConfirm);
          await r.enter();
          expect(r.canvas.renames, isEmpty, reason: '"$text"');
          expect(r.renameDialog, findsOneWidget, reason: '"$text"');
        }

        await r.type('Weekly review 2');
        await r.tapKey(r.renameConfirm);
        expect(r.canvas.renames, hasLength(1), reason: 'enabled');
        expect(r.renameDialog, findsNothing);
      },
    );

    testWidgets(
      'typing Weekly review 2 and pressing Return sends exactly one renameCanvas with the row version closes the dialog and bumps the revision once',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        final before = r.revision;

        await r.type('Weekly review 2');
        await r.enter();

        expect(r.canvas.renames, [
          (
            canvasId: W370.weekly,
            title: 'Weekly review 2',
            expectedVersion: W370.weeklyVersion,
          ),
        ]);
        expect(r.renameDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(
          find.descendant(
            of: r.rowFinder(W370.weekly),
            matching: find.text('Weekly review 2'),
          ),
          findsOneWidget,
          reason: 'the rail re-reads the new title',
        );
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets('text with outer spaces is sent trimmed', (tester) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.reading);

      await r.type('  Q1 plans 2027  ');
      await r.tapKey(r.renameConfirm);

      expect(r.canvas.renames, [
        (
          canvasId: W370.reading,
          title: 'Q1 plans 2027',
          expectedVersion: W370.readingVersion,
        ),
      ]);
    });

    testWidgets('Esc and Cancel close the rename dialog and send nothing', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      final before = r.revision;

      await r.openRename(W370.weekly);
      await r.type('Weekly review 2');
      await r.escape();
      expect(r.renameDialog, findsNothing, reason: 'Esc');

      await r.openRename(W370.weekly);
      await r.type('Weekly review 2');
      await r.tapKey(r.renameCancel);
      expect(r.renameDialog, findsNothing, reason: 'Cancel');

      expect(r.canvas.renames, isEmpty);
      expect(r.revision, before);
      expect(r.snackBar, findsNothing);
    });

    testWidgets(
      'a title_conflict shows the inline already exists error and keeps the dialog open with the typed text',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'title_conflict',
          'a canvas titled Q1 plans already exists',
          {'existing_id': W370.q1},
        );
        await r.openRename(W370.weekly);
        final before = r.revision;

        await r.type('Q1 plans');
        await r.enter();

        expect(r.renameDialog, findsOneWidget);
        expect(
          r.textUnder(r.renameError),
          'A canvas called “Q1 plans” already exists',
        );
        expect(r.fieldController.text, 'Q1 plans');
        expect(r.revision, before, reason: 'nothing is refreshed');
        expect(r.snackBar, findsNothing);
        expect(r.canvas.renames, hasLength(1));
      },
    );

    testWidgets(
      'another rename failure shows the server message without its label inline and keeps the dialog open',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'internal',
          'title invalid: title too long (201 chars, max 200)',
        );
        await r.openRename(W370.weekly);

        await r.type('Weekly review 3');
        await r.tapKey(r.renameConfirm);

        expect(r.renameDialog, findsOneWidget);
        final shown = r.textUnder(r.renameError);
        expect(shown, 'title invalid: title too long (201 chars, max 200)');
        expect(shown, isNot(contains('canvas rename failed')));
        expect(r.fieldController.text, 'Weekly review 3');
        expect(r.snackBar, findsNothing);
      },
    );
  });

  group('delete confirm (AC 9-12)', () {
    testWidgets(
      'Delete opens the delete confirm with its title body hint and Cancel focused',
      (tester) async {
        final r = await pumpWi370(tester);

        await r.openDelete(W370.weekly);

        expect(r.menu, findsNothing, reason: 'the menu closes');
        expect(r.deleteDialog, findsOneWidget);
        final text = r.textUnder(r.deleteDialog);
        expect(text, contains('Delete canvas “Weekly review”?'));
        expect(
          text,
          contains('Its notes and links stay. This can’t be undone.'),
        );
        expect(text, contains('default · ↵ esc'));
        expect(r.textUnder(r.deleteCancel), 'Cancel');
        final confirm = r.textUnder(r.deleteConfirm);
        expect(confirm, contains('Delete'));
        expect(confirm, contains('⌘⌫'));
        expect(r.focusIsOn(r.deleteCancel), isTrue, reason: 'Cancel default');
        expect(r.focusIsOn(r.deleteConfirm), isFalse);
      },
    );

    testWidgets(
      'Return and Esc in the delete confirm each close it and send nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        final before = r.revision;

        await r.openDelete(W370.weekly);
        await r.enter();
        expect(r.deleteDialog, findsNothing, reason: 'Return cancels');

        await r.openDelete(W370.weekly);
        await r.escape();
        expect(r.deleteDialog, findsNothing, reason: 'Esc cancels');

        await r.openDelete(W370.weekly);
        await r.tapKey(r.deleteCancel);
        expect(r.deleteDialog, findsNothing, reason: 'Cancel');

        expect(r.canvas.deletes, isEmpty);
        expect(r.revision, before);
        expect(r.railIds, contains(W370.weekly));
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'Cmd Backspace in the delete confirm sends exactly one deleteCanvas bumps the revision once and the row leaves the rail',
      (tester) async {
        final r = await pumpWi370(tester, tabs: const [NoteTab(W370.note)]);
        await r.openDelete(W370.q1);
        final before = r.revision;

        // A plain Backspace does not delete.
        await r.press(LogicalKeyboardKey.backspace);
        expect(r.canvas.deletes, isEmpty, reason: 'plain Backspace');
        expect(r.deleteDialog, findsOneWidget);

        await r.cmdBackspace();

        expect(r.canvas.deletes, [
          (canvasId: W370.q1, expectedVersion: W370.q1Version),
        ]);
        expect(r.deleteDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(r.rowFinder(W370.q1), findsNothing);
        expect(r.railIds, [W370.weekly, W370.reading]);
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets(
      'a click on Delete in the confirm sends exactly one deleteCanvas bumps the revision once and the row leaves the rail',
      (tester) async {
        final r = await pumpWi370(tester, tabs: const [NoteTab(W370.note)]);
        await r.openDelete(W370.reading);
        final before = r.revision;

        await r.tapKey(r.deleteConfirm);

        expect(r.canvas.deletes, [
          (canvasId: W370.reading, expectedVersion: W370.readingVersion),
        ]);
        expect(r.deleteDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(r.rowFinder(W370.reading), findsNothing);
      },
    );

    testWidgets(
      'deleting a canvas open in two tabs one zoomed closes both and keeps the other tabs',
      (tester) async {
        final r = await pumpWi370(
          tester,
          tabs: const [
            CanvasTab(W370.weekly),
            CanvasTab(W370.weekly, zoomedNoteId: W370.zoomed),
            NoteTab(W370.note),
            CanvasTab(W370.q1),
          ],
        );
        expect(r.openTabs, hasLength(4));

        await r.openDelete(W370.weekly);
        await r.cmdBackspace();

        expect(r.canvas.deletes, hasLength(1));
        expect(
          r.openTabs.whereType<CanvasTab>().where((t) => t.id == W370.weekly),
          isEmpty,
        );
        expect(r.openTabs, [
          const NoteTab(W370.note),
          const CanvasTab(W370.q1),
        ]);
      },
    );
  });

  group('stale and missing canvases (AC 13, 14)', () {
    for (final (code, message, renameName, deleteName) in [
      (
        'version_conflict',
        'version conflict: expected 7, found 8',
        'a version_conflict from rename closes the dialog bumps the revision once and shows the changed elsewhere snackbar',
        'a version_conflict from delete closes the confirm bumps the revision once and shows the changed elsewhere snackbar',
      ),
      (
        'not_found',
        'canvas not found',
        'a not_found from rename closes the dialog bumps the revision once and shows the changed elsewhere snackbar',
        'a not_found from delete closes the confirm bumps the revision once and shows the changed elsewhere snackbar',
      ),
    ]) {
      testWidgets(renameName, (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1('canvas rename', code, message);
        await r.openRename(W370.weekly);
        final before = r.revision;

        await r.type('Weekly review 2');
        await r.enter();

        expect(r.renameDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.renameError, findsNothing);
        expect(r.canvas.renames, hasLength(1), reason: 'never retried');
      });

      testWidgets(deleteName, (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1('canvas rm', code, message);
        await r.openDelete(W370.weekly);
        final before = r.revision;

        await r.tapKey(r.deleteConfirm);

        expect(r.deleteDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.canvas.deletes, hasLength(1), reason: 'never retried');
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      });
    }
  });

  group('older hosted servers (AC 15, 16)', () {
    testWidgets(
      'on a hosted vault without canvas_edits both items show both dialogs open and confirming sends nothing and shows the update memex snackbar',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps'},
        );
        final before = r.revision;

        await r.rightClick(W370.weekly);
        expect(r.menuRename, findsOneWidget);
        expect(r.menuDelete, findsOneWidget);
        await r.tapKey(r.menuRename);
        expect(r.renameDialog, findsOneWidget);
        await r.type('Weekly review 2');
        await r.enter();
        expect(r.renameDialog, findsNothing);
        expect(r.snackText, wi370UpdateText);
        expect(r.renameError, findsNothing);

        // Let the first snackbar go before the second flow.
        ScaffoldMessenger.of(r.hostContext).removeCurrentSnackBar();
        await r.land();

        await r.openDelete(W370.weekly);
        expect(r.deleteDialog, findsOneWidget);
        await r.cmdBackspace();
        expect(r.deleteDialog, findsNothing);
        expect(r.snackText, wi370UpdateText);

        expect(r.canvas.renames, isEmpty);
        expect(r.canvas.deletes, isEmpty);
        expect(r.revision, before);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'on a hosted vault listing canvas_edits a method_not_allowed rename or delete shows the update memex snackbar and closes the dialog',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'method_not_allowed',
          'method not allowed',
        );

        await r.openRename(W370.weekly);
        await r.type('Weekly review 2');
        await r.enter();
        expect(r.renameDialog, findsNothing);
        expect(r.renameError, findsNothing);
        expect(r.snackText, wi370UpdateText);
        expect(r.canvas.renames, hasLength(1));

        ScaffoldMessenger.of(r.hostContext).removeCurrentSnackBar();
        await r.land();
        r.canvas.writeError = wi370C1(
          'canvas rm',
          'method_not_allowed',
          'method not allowed',
        );

        await r.openDelete(W370.weekly);
        await r.tapKey(r.deleteConfirm);
        expect(r.deleteDialog, findsNothing);
        expect(r.snackText, wi370UpdateText);
        expect(r.canvas.deletes, hasLength(1));
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );
  });
}
