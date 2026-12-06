// WI #369 (B7, Spec #349 R85, TD10, TD13; ruling D11): ⌘Z / ⇧⌘Z on a
// desktop canvas. Steps: a move (one drag of one card, recorded from B6's
// persist path), an add (a note dropped on the canvas), a remove (one ⌫ or
// menu action, every note in it). Undo replays the inverse through the
// canvas ops, redo replays the step, a new step clears redo, links never
// make steps. A replay that fails with `not_found` shows
// `Can't undo: the note or canvas is gone.` and drops the step. History is
// per canvas, survives tab switches and is dropped with the canvas's last
// tab. ⌘Z typed in a text field acts on the field.
// Every test runs on macOS (desktop only).
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

Wi89Move _wi369Move(String noteId, Offset at) =>
    (canvasId: W369.board, noteId: noteId, x: at.dx, y: at.dy, zOrder: null);

Wi89Add _wi369Add(String noteId, Offset at) =>
    (canvasId: W369.board, noteId: noteId, x: at.dx, y: at.dy);

Wi367Remove _wi369Rm(String noteId) => (canvasId: W369.board, noteId: noteId);

void main() {
  group('moves', () {
    testWidgets(
      'after dragging a card Cmd Z sends one moveNode back to its start and the card moves back and Shift Cmd Z sends one moveNode to its end',
      (tester) async {
        final r = await pumpWi369(tester);
        final q = await r.drag(W369.reading, const Offset(100, 150));
        expect(r.canvas.moves, [_wi369Move(W369.reading, q)]);
        expect(q, isNot(W369.readingAt));

        await r.undo();
        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
        expect(r.layoutAt(W369.reading), W369.readingAt, reason: 'moved back');

        await r.redo();
        expect(r.canvas.moves, hasLength(3));
        expect(r.canvas.moves[2], _wi369Move(W369.reading, q));
        expect(r.layoutAt(W369.reading), q);
        expect(r.canvas.adds, isEmpty);
        expect(r.canvas.removes, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'a new step after an undo clears the redo stack so Shift Cmd Z sends nothing',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.drag(W369.reading, const Offset(100, 150));
        await r.undo();
        expect(r.canvas.moves, hasLength(2));

        await r.drag(W369.inbox, const Offset(200, 120));
        expect(r.canvas.moves, hasLength(3));

        await r.redo();
        expect(r.canvas.writeCount, 3, reason: 'redo was cleared');

        await r.undo();
        expect(r.canvas.moves, hasLength(4));
        expect(r.canvas.moves[3], _wi369Move(W369.inbox, W369.inboxAt));
      },
      variant: macOnly,
    );
  });

  group('adds and removes', () {
    testWidgets(
      'after dropping a note Cmd Z sends one removeFromCanvas for it and Shift Cmd Z sends one addToCanvas at the drop position',
      (tester) async {
        final r = await pumpWi369(tester);
        final at = await r.dropGarden(const Offset(500, 300));
        expect(r.canvas.adds, [_wi369Add(W369.garden, at)]);
        expect(r.nodeIds(), contains(W369.garden));

        // Straight after the drop, with no click in between.
        await r.undo();
        expect(r.canvas.removes, [_wi369Rm(W369.garden)]);
        expect(r.canvas.adds, hasLength(1));
        expect(r.nodeIds(), isNot(contains(W369.garden)));

        await r.redo();
        expect(r.canvas.adds, hasLength(2));
        expect(r.canvas.adds[1], _wi369Add(W369.garden, at));
        expect(r.canvas.removes, hasLength(1));
        expect(r.nodeIds(), contains(W369.garden));
        expect(r.layoutAt(W369.garden), at);
      },
      variant: macOnly,
    );

    testWidgets(
      'after removing two cards in one action Cmd Z adds both back at their former positions as one step and Shift Cmd Z removes both again',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();
        expect(r.canvas.removes, hasLength(2));

        // Straight after the remove, with no click in between.
        await r.undo();
        expect(r.canvas.adds, hasLength(2));
        expect(
          r.canvas.adds,
          containsAll([
            _wi369Add(W369.reading, W369.readingAt),
            _wi369Add(W369.inbox, W369.inboxAt),
          ]),
        );
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.layoutAt(W369.reading), W369.readingAt);
        expect(r.layoutAt(W369.inbox), W369.inboxAt);

        await r.redo();
        expect(r.canvas.removes, hasLength(4));
        expect(
          r.canvas.removes.sublist(2),
          containsAll([_wi369Rm(W369.reading), _wi369Rm(W369.inbox)]),
        );
        expect(r.nodeIds(), {W369.weekly, W369.q1});

        await r.redo();
        expect(r.canvas.writeCount, 6, reason: 'one step, redone once');
      },
      variant: macOnly,
    );
  });

  group('links', () {
    testWidgets('creating and editing a link record no undo step', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.robot().linkNodes(W369.q1, W369.inbox, kind: 'extends');
      expect(r.notes.addedLinks, hasLength(1));
      await r.robot().selectEdge(r.container, W369.linkQ1);
      await r.robot().saveEdge(r.container, label: 'goals');
      expect(r.notes.updatedLinks, hasLength(1));

      await r.clickEmpty();
      await r.undo();
      expect(r.canvas.writeCount, 0, reason: 'no step to undo');
      expect(r.notes.addedLinks, hasLength(1));
      expect(r.notes.updatedLinks, hasLength(1));

      // A move after the link edits is the only step.
      await r.drag(W369.reading, const Offset(100, 150));
      await r.undo();
      expect(r.canvas.moves, hasLength(2));
      expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
      await r.undo();
      expect(r.canvas.writeCount, 2);
      expect(r.notes.addedLinks, hasLength(1));
      expect(r.notes.updatedLinks, hasLength(1));
    }, variant: macOnly);
  });

  group('failed undo', () {
    testWidgets(
      'an undo whose replay fails with not_found shows the failed undo snackbar drops the step and the next Cmd Z undoes the step before it',
      (tester) async {
        final r = await pumpWi369(tester);
        final qReading = await r.drag(W369.reading, const Offset(100, 150));
        await r.drag(W369.inbox, const Offset(200, 120));
        expect(r.canvas.moves, hasLength(2));

        r.canvas.failWith = (op, noteId) => op == 'move' && noteId == W369.inbox
            ? wi369NotFound('canvas move')
            : null;
        await r.undo();
        expect(r.canvas.moves, hasLength(3), reason: 'the replay was tried');
        expect(r.snackBarTexts, [wi369GoneText]);

        r.canvas.failWith = null;
        await r.undo();
        expect(r.canvas.moves, hasLength(4));
        expect(r.canvas.moves[3], _wi369Move(W369.reading, W369.readingAt));

        await r.redo();
        expect(r.canvas.moves, hasLength(5));
        expect(r.canvas.moves[4], _wi369Move(W369.reading, qReading));

        await r.redo();
        expect(
          r.canvas.moves,
          hasLength(5),
          reason: 'the dropped step is gone',
        );
      },
      variant: macOnly,
    );
  });

  group('history scope', () {
    testWidgets(
      'undo history is per canvas and survives a tab switch and is dropped when the canvas last tab closes',
      (tester) async {
        final r = await pumpWi369(
          tester,
          tabs: const [CanvasTab(W369.board), CanvasTab(W369.other)],
        );
        final q = await r.drag(W369.reading, const Offset(100, 150));

        // Canvas Other never replays the board's step.
        r.tabsNotifier.setActive(1);
        await r.land();
        expect(r.view(W369.other), findsOneWidget);
        expect(r.view(), findsNothing, reason: 'the board unmounted');
        await r.clickEmpty(W369.other);
        await r.undo();
        expect(r.canvas.writeCount, 1);

        // Back on the board its step is still there.
        r.tabsNotifier.setActive(0);
        await r.land();
        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
        await r.redo();
        expect(r.canvas.moves[2], _wi369Move(W369.reading, q));

        // Close the board's only tab and open it again: nothing to undo.
        r.tabsNotifier.closeAt(0);
        await r.land();
        r.tabsNotifier.openOrFocus(const CanvasTab(W369.board));
        await r.land();
        expect(r.view(), findsOneWidget);
        await r.clickEmpty();
        await r.undo();
        await r.redo();
        expect(r.canvas.writeCount, 3);
      },
      variant: macOnly,
    );
  });

  group('text fields keep their keys', () {
    testWidgets(
      'Cmd Z and Shift Cmd Z typed in the edge inspector label field act on the field and send no canvas write',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.drag(W369.reading, const Offset(100, 150));
        expect(r.canvas.writeCount, 1);

        await r.robot().selectEdge(r.container, W369.linkReading);
        await tester.tap(r.labelField);
        await tester.pump();
        await tester.enterText(r.labelField, 'ties');
        await tester.pump(const Duration(seconds: 1));
        await tester.enterText(r.labelField, 'ties more');
        await tester.pump(const Duration(seconds: 1));

        await r.undo();
        expect(r.labelText, 'ties', reason: 'the field undid its edit');
        expect(r.canvas.writeCount, 1);

        await r.redo();
        expect(r.labelText, 'ties more', reason: 'the field redid its edit');
        expect(r.canvas.writeCount, 1);
        expect(r.notes.updatedLinks, isEmpty);

        // Back on the canvas Cmd Z undoes the drag.
        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
      },
      variant: macOnly,
    );
  });
}
