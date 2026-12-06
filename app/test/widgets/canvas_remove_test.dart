// WI #369 (B7, Spec #349 R83, R86; rulings D5, D23; design pack
// packs/369.md, board X1 cells 01 and 03): Remove from canvas.
// - ⌫ or forward Delete while the canvas has focus, or the node menu's
//   `Remove from canvas`, sends one `removeFromCanvas` per selected note and
//   then one revision bump. The cards and their links leave at once (hidden
//   while the writes run) and come back if a write fails. Nothing stays
//   selected. The notes are never written.
// - ⌫ and Delete never act while a text field has focus.
// - Right-click opens `canvas-node-menu` (196x66, centred 8 px under the
//   card, flipping at the window edges): `Open note` (as double click) and
//   `Remove from canvas` with `⌫`.
// - The undo toast (`canvas-undo-toast`, 20 px from the right and 14 px above
//   the bottom of the canvas pane, 40 px high) stays 6 s:
//   `Removed “<title>” from the canvas. The note is unchanged.` or
//   `Removed <n> notes from the canvas. The notes are unchanged.`, with
//   `Undo ⌘Z` (`canvas-undo-toast-undo`).
// - Hosted vault without `canvas_edits`, or a remove refused with
//   `method_not_allowed` / a non-C1 `HTTP 405`: the snackbar
//   `Update memex to rename or delete canvases` and the cards stay or return.
// Every test runs on macOS (desktop only).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_state.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

const _wi369ReadingToast =
    'Removed “Reading queue” from the canvas. The note is unchanged.';
const _wi369TwoToast =
    'Removed 2 notes from the canvas. The notes are unchanged.';

Wi367Remove _wi369Rm(String noteId) => (canvasId: W369.board, noteId: noteId);

/// Asserts the remove wrote nothing but placements: no move, no add, no
/// link write, no CLI call.
void _wi369ExpectOnlyRemoves(Wi369Rig r) {
  expect(r.canvas.moves, isEmpty);
  expect(r.canvas.adds, isEmpty);
  expect(r.notes.addedLinks, isEmpty);
  expect(r.notes.updatedLinks, isEmpty);
  expect(r.cli.calls, isEmpty, reason: 'no notes write');
}

void main() {
  group('Backspace and Delete', () {
    testWidgets(
      'Backspace with one card selected removes the card and its links in the same frame sends one removeFromCanvas and bumps the revision once',
      (tester) async {
        final r = await pumpWi369(tester);
        r.canvas.holdRemoves = true;
        final revision = r.revision;

        await r.click(W369.reading);
        await r.backspace();

        // Same frame, write still held: the card and its link are gone.
        expect(r.nodeIds(), isNot(contains(W369.reading)));
        expect(r.nodeIds(), containsAll([W369.weekly, W369.inbox, W369.q1]));
        expect(r.edgeIds(), isNot(contains(W369.linkReading)));
        expect(r.edgeIds(), containsAll([W369.linkInbox, W369.linkQ1]));
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.revision, revision, reason: 'no bump before the write lands');
        expect(r.selectedIds(), isEmpty, reason: 'nothing stays selected');

        r.canvas.heldRemoves.single.complete();
        await r.land();

        expect(r.revision, revision + 1);
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.nodeIds(), isNot(contains(W369.reading)));
        _wi369ExpectOnlyRemoves(r);
        expect(r.toast, findsOneWidget);
        expect(r.textIn(r.toast), startsWith(_wi369ReadingToast));
        expect(r.textIn(r.toastUndo).replaceAll(' ', ''), 'Undo⌘Z');
        expect(find.byType(SnackBar), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'the forward Delete key removes the selected card like Backspace',
      (tester) async {
        final r = await pumpWi369(tester);
        final revision = r.revision;

        await r.click(W369.reading);
        await r.forwardDelete();
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.nodeIds(), isNot(contains(W369.reading)));
        expect(r.edgeIds(), isNot(contains(W369.linkReading)));
        expect(r.revision, revision + 1);
        expect(r.selectedIds(), isEmpty);
        _wi369ExpectOnlyRemoves(r);
        expect(r.textIn(r.toast), startsWith(_wi369ReadingToast));
      },
      variant: macOnly,
    );

    testWidgets(
      'Backspace with two cards selected sends two removeFromCanvas calls shows the two notes toast and records one undo step',
      (tester) async {
        final r = await pumpWi369(tester);
        final revision = r.revision;

        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();

        expect(r.canvas.removes, hasLength(2));
        expect(
          r.canvas.removes,
          containsAll([_wi369Rm(W369.reading), _wi369Rm(W369.inbox)]),
        );
        expect(r.revision, revision + 1, reason: 'one bump for the action');
        expect(r.nodeIds(), {W369.weekly, W369.q1});
        expect(r.edgeIds(), [W369.linkQ1]);
        expect(r.selectedIds(), isEmpty);
        _wi369ExpectOnlyRemoves(r);
        expect(
          r.textIn(r.toast),
          startsWith('Removed 2 notes from the canvas.'),
        );
        expect(r.textIn(r.toast), startsWith(_wi369TwoToast));

        // One step: the first Cmd Z puts both back, the second sends nothing.
        await r.undo();
        expect(r.canvas.adds, hasLength(2));
        await r.undo();
        expect(r.canvas.adds, hasLength(2));
        expect(r.canvas.removes, hasLength(2));
        expect(r.canvas.moves, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'Backspace with nothing selected removes nothing and shows no toast',
      (tester) async {
        final r = await pumpWi369(tester);

        await r.clickEmpty();
        await r.backspace();
        await r.land();
        expect(r.canvas.removes, isEmpty);
        expect(r.toast, findsNothing);

        await r.click(W369.q1);
        await r.backspace();
        await r.land();
        expect(r.canvas.removes, [_wi369Rm(W369.q1)]);
      },
      variant: macOnly,
    );

    testWidgets(
      'holding Backspace sends one removeFromCanvas per selected card',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.backspace,
          platform: 'macos',
        );
        await tester.pump();
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(
            LogicalKeyboardKey.backspace,
            platform: 'macos',
          );
          await tester.pump();
        }
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.backspace,
          platform: 'macos',
        );
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.q1});
      },
      variant: macOnly,
    );
  });

  group('text fields keep their keys', () {
    testWidgets(
      'Backspace and Delete typed in the edge inspector label field edit the text and remove nothing',
      (tester) async {
        final r = await pumpWi369(tester);
        // A node selection and the inspector at once, so only the focus
        // guard stands between the keys and a remove.
        r.container
            .read(canvasSelectionProvider(W369.board).notifier)
            .state = const CanvasSelection(
          selectedNodeIds: {W369.reading},
          selectedEdgeId: W369.linkReading,
        );
        await tester.pump();
        expect(r.inspector, findsOneWidget);
        await tester.tap(r.labelField);
        await tester.pump();
        await tester.enterText(r.labelField, 'ties');
        await tester.pump();

        await r.backspace();
        await r.land();
        expect(r.labelText, 'tie');
        expect(r.canvas.removes, isEmpty);

        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'tie',
            selection: TextSelection.collapsed(offset: 0),
          ),
        );
        await tester.pump();
        await r.forwardDelete();
        await r.land();
        expect(r.labelText, 'ie');
        expect(r.canvas.removes, isEmpty);
        expect(r.nodeIds(), contains(W369.reading));

        // Back on the canvas the same key removes the selected card.
        await r.clickEmpty();
        await r.click(W369.reading);
        await r.backspace();
        await r.land();
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
      },
      variant: macOnly,
    );

    testWidgets(
      'Backspace typed in the link popover label field edits the text and removes nothing',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.pause();

        await r.robot().startLink(W369.q1, W369.inbox);
        expect(find.byKey(const Key('link-popover')), findsOneWidget);
        expect(r.selectedIds(), isNotEmpty);
        await tester.enterText(r.labelField, 'cites');
        await tester.pump();

        await r.backspace();
        await r.land();
        expect(r.labelText, 'cite');
        expect(r.canvas.removes, isEmpty);

        await tester.tap(find.byKey(const Key('link-popover-cancel')));
        await r.robot().settle();
        await r.click(W369.reading);
        await r.backspace();
        await r.land();
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
      },
      variant: macOnly,
    );
  });

  group('node menu', () {
    testWidgets(
      'right clicking an unselected card selects it alone and opens the node menu with Open note and Remove from canvas showing the Backspace glyph',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.inbox);
        await r.pause();

        await r.rightClick(W369.reading);

        expect(r.selectedIds(), {W369.reading});
        expect(r.menu, findsOneWidget);
        expect(r.textIn(r.menuOpen), 'Open note');
        expect(
          find.descendant(
            of: r.menuRemove,
            matching: find.text('Remove from canvas'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: r.menuRemove, matching: find.text('⌫')),
          findsOneWidget,
        );
        expect(
          r.canvas.writeCount,
          0,
          reason: 'opening the menu writes nothing',
        );
      },
      variant: macOnly,
    );

    testWidgets('the node menu is 196 by 66 and centred 8 px under the card', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.reading);

      final card = tester.getRect(r.node(W369.reading));
      final menu = tester.getRect(r.menu);
      expect(menu.width, closeTo(196, 0.5));
      expect(menu.height, closeTo(66, 0.5));
      expect(menu.center.dx, closeTo(card.center.dx, 0.5));
      expect(menu.top, closeTo(card.bottom + 8, 2.5));
    }, variant: macOnly);

    testWidgets(
      'the node menu of a card near the right window edge opens to the left with its right edge inside the window',
      (tester) async {
        final r = await pumpWi369(tester, tabs: const [CanvasTab(W369.edges)]);
        await r.rightClick(W369.far);

        final card = tester.getRect(r.node(W369.far));
        final menu = tester.getRect(r.menu);
        expect(card.right, lessThanOrEqualTo(800));
        expect(menu.right, lessThanOrEqualTo(800), reason: 'inside the window');
        expect(menu.right, closeTo(card.right, 0.5), reason: 'flipped left');
        expect(menu.left, lessThan(card.center.dx - 98));
        expect(menu.width, closeTo(196, 0.5));
      },
      variant: macOnly,
    );

    testWidgets(
      'the node menu of a card near the bottom window edge opens above the card inside the window',
      (tester) async {
        final r = await pumpWi369(tester, tabs: const [CanvasTab(W369.edges)]);
        await r.rightClick(W369.low);

        final card = tester.getRect(r.node(W369.low));
        final menu = tester.getRect(r.menu);
        expect(
          menu.bottom,
          lessThanOrEqualTo(600),
          reason: 'inside the window',
        );
        expect(menu.bottom, lessThanOrEqualTo(card.top), reason: 'flipped up');
        expect(menu.height, closeTo(66, 0.5));
      },
      variant: macOnly,
    );

    testWidgets(
      'right clicking a card inside a multi selection keeps the selection and Remove from canvas removes every selected card',
      (tester) async {
        final r = await pumpWi369(tester);
        final revision = r.revision;
        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.pause();

        await r.rightClick(W369.reading);
        expect(r.selectedIds(), {W369.reading, W369.inbox});
        expect(r.menu, findsOneWidget);

        await tester.tap(r.menuRemove);
        await r.land();

        expect(r.canvas.removes, hasLength(2));
        expect(
          r.canvas.removes,
          containsAll([_wi369Rm(W369.reading), _wi369Rm(W369.inbox)]),
        );
        expect(r.revision, revision + 1);
        expect(r.nodeIds(), {W369.weekly, W369.q1});
        expect(r.menu, findsNothing);
        expect(r.selectedIds(), isEmpty);
        _wi369ExpectOnlyRemoves(r);
        expect(r.textIn(r.toast), startsWith(_wi369TwoToast));
      },
      variant: macOnly,
    );

    testWidgets(
      'Remove from canvas in the node menu of one card removes it and shows its toast',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.rightClick(W369.reading);
        await tester.tap(r.menuRemove);
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.nodeIds(), isNot(contains(W369.reading)));
        expect(r.textIn(r.toast), startsWith(_wi369ReadingToast));
      },
      variant: macOnly,
    );

    testWidgets(
      'Open note in the node menu navigates exactly as a double click does',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.doubleClick(W369.reading);
        final byDoubleClick = List<WorkspaceTab>.of(r.tabs.navigated);
        expect(byDoubleClick, [
          const CanvasTab(W369.board, zoomedNoteId: W369.reading),
        ]);

        r.tabsNotifier.back();
        await r.land();
        expect(r.view(), findsOneWidget);
        r.tabs.navigated.clear();
        await r.pause();

        await r.rightClick(W369.reading);
        await tester.tap(r.menuOpen);
        await r.land();

        expect(r.tabs.navigated, byDoubleClick);
        expect(r.menu, findsNothing);
        expect(r.canvas.writeCount, 0);
      },
      variant: macOnly,
    );
  });

  group('undo toast', () {
    testWidgets('the undo toast is present at 5.9 s and gone at 6.1 s', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.click(W369.reading);
      await r.backspace();
      await r.land();
      expect(r.toast, findsOneWidget);

      await tester.pump(const Duration(milliseconds: 5900));
      expect(r.toast, findsOneWidget, reason: 'present at 5.9 s');

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(r.toast, findsNothing, reason: 'gone at 6.1 s');
    }, variant: macOnly);

    testWidgets(
      'tapping Undo in the toast adds every removed note back at its former x and y and the cards return',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();
        expect(r.nodeIds(), {W369.weekly, W369.q1});

        await tester.tap(r.toastUndo);
        await r.land();

        expect(r.canvas.adds, hasLength(2));
        expect(
          r.canvas.adds,
          containsAll([
            (
              canvasId: W369.board,
              noteId: W369.reading,
              x: W369.readingAt.dx,
              y: W369.readingAt.dy,
            ),
            (
              canvasId: W369.board,
              noteId: W369.inbox,
              x: W369.inboxAt.dx,
              y: W369.inboxAt.dy,
            ),
          ]),
        );
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.layoutAt(W369.reading), W369.readingAt);
        expect(r.layoutAt(W369.inbox), W369.inboxAt);
        expect(r.edgeIds(), contains(W369.linkReading));
      },
      variant: macOnly,
    );

    testWidgets(
      'the undo toast sits 20 px from the right and 14 px above the bottom of the canvas pane and is 40 px high',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.backspace();
        await r.land();

        final pane = tester.getRect(r.view());
        final toast = tester.getRect(r.toast);
        expect(toast.right, closeTo(pane.right - 20, 0.5));
        expect(toast.bottom, closeTo(pane.bottom - 14, 0.5));
        expect(toast.height, closeTo(40, 0.5));
        expect(toast.width, lessThanOrEqualTo(pane.width - 40));
      },
      variant: macOnly,
    );
  });

  group('older hosted servers', () {
    testWidgets(
      'on a hosted vault without canvas_edits Backspace shows the update memex snackbar keeps the cards and sends no remove',
      (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'mind_maps'},
        );
        final revision = r.revision;

        await r.click(W369.reading);
        await r.backspace();
        await r.land();

        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.canvas.removes, isEmpty);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.edgeIds(), contains(W369.linkReading));
        expect(r.toast, findsNothing);
        expect(r.revision, revision);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault without canvas_edits Remove from canvas in the node menu shows the update memex snackbar and sends no remove',
      (tester) async {
        final r = await pumpWi369(tester, vault: wi369Hosted);

        await r.rightClick(W369.reading);
        await tester.tap(r.menuRemove);
        await r.land();

        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.canvas.removes, isEmpty);
        expect(r.nodeIds(), contains(W369.reading));
        expect(r.toast, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault listing canvas_edits a remove refused with method_not_allowed shows the update memex snackbar and the cards come back',
      (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );
        r.canvas.failWith = (op, _) => op == 'remove'
            ? MemexException.fromC1('canvas remove', <String, Object?>{
                'code': 'method_not_allowed',
                'message': 'Method Not Allowed',
              })
            : null;

        await r.click(W369.reading);
        await r.backspace();
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.edgeIds(), contains(W369.linkReading));
        expect(r.toast, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault listing canvas_edits a remove refused with a non C1 HTTP 405 shows the update memex snackbar and the cards come back',
      (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'canvas_edits'},
        );
        r.canvas.failWith = (op, _) =>
            op == 'remove' ? HostedStatusException('canvas remove', 405) : null;

        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();

        // Board order: Inbox zero habit goes first, is refused and ends the
        // run: exactly one remove was sent.
        expect(r.canvas.removes, [_wi369Rm(W369.inbox)]);
        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.toast, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault listing canvas_edits a remove that fails otherwise shows its own error and the cards come back',
      (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'canvas_edits'},
        );
        r.canvas.failWith = (op, _) => op == 'remove'
            ? MemexException.fromC1('canvas remove', <String, Object?>{
                'code': 'internal',
                'message': 'disk full',
              })
            : null;

        await r.click(W369.reading);
        await r.backspace();
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.snackBarTexts, hasLength(1));
        expect(r.snackBarTexts.single, contains('disk full'));
        expect(r.snackBarTexts.single, isNot(contains(wi369UpdateText)));
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.edgeIds(), contains(W369.linkReading));
        expect(r.toast, findsNothing);
      },
      variant: macOnly,
    );
  });
}
