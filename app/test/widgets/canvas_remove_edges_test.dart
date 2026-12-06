// WI #369 (B7, Spec #349 R83, R86; rulings D5, D23): the contracts of Remove
// from canvas the first tests leave unpinned.
// - A held key removes once even when the removal is refused (the repeats of
//   a held Backspace send no second Update memex snackbar).
// - A vault without write access removes nothing and says nothing.
// - A multi-note remove that fails part way keeps the notes it removed as one
//   undo step with one revision bump, brings the rest back and shows the
//   error, not the toast.
// - A write that finds the vault unreachable brings the cards back with the
//   unreachable snackbar only.
// - A card taken off the canvas can be placed on it again (the local hide
//   ends when a refetch no longer places it).
// - A new undo step, an undo and a redo end the toast.
// - A removed card's unsaved drag goes with it: no move is sent for it, a
//   re-dropped card shows at its new position, and a failed remove brings
//   the drag back and saves it.
// - A multi-note remove goes on after a tab switch unmounts the canvas.
// - The node menu rows and the toast Undo are buttons (label, tap action,
//   leaf node) a keyboard can focus and activate with Enter.
// Every test runs on macOS (desktop only).
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_undo.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/errors.dart';

import '../support/canvas_robot.dart' show wi89Debounce;
import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

Wi367Remove _wi369Rm(String noteId) => (canvasId: W369.board, noteId: noteId);

/// Presses [noteId]'s card, drags it by [delta] and lets go without waiting:
/// its save is still on the persist debounce. The card stays selected.
Future<void> _wi369DragNoWait(
  WidgetTester tester,
  Wi369Rig r,
  String noteId,
  Offset delta,
) async {
  final gesture = await tester.startGesture(
    tester.getCenter(r.node(noteId)),
    kind: PointerDeviceKind.mouse,
  );
  for (var i = 0; i < 4; i++) {
    await gesture.moveBy(delta / 4);
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
}

void main() {
  group('refused removals', () {
    for (final held in <(String, LogicalKeyboardKey)>[
      (
        'holding Backspace on a hosted vault without canvas_edits shows the update memex snackbar once',
        LogicalKeyboardKey.backspace,
      ),
      (
        'holding forward Delete on a hosted vault without canvas_edits shows the update memex snackbar once',
        LogicalKeyboardKey.delete,
      ),
    ]) {
      testWidgets(held.$1, (tester) async {
        final r = await pumpWi369(tester, vault: wi369Hosted);
        await r.click(W369.reading);

        await tester.sendKeyDownEvent(held.$2, platform: 'macos');
        await tester.pump();
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(held.$2, platform: 'macos');
          await tester.pump();
        }
        await tester.sendKeyUpEvent(held.$2, platform: 'macos');
        await tester.pump();
        expect(r.snackBarTexts, [wi369UpdateText]);

        // The repeats queued nothing behind it.
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 3));
        }
        expect(r.snackBarTexts, isEmpty);
        expect(r.canvas.removes, isEmpty);
        expect(r.selectedIds(), {W369.reading}, reason: 'still selected');
      }, variant: macOnly);
    }

    testWidgets(
      'on a vault without write access Backspace removes nothing and shows nothing',
      (tester) async {
        final r = await pumpWi369(tester, canWrite: false);
        await r.click(W369.reading);

        await r.backspace();
        await r.land();

        expect(r.canvas.removes, isEmpty);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.toast, findsNothing);
        expect(r.snackBarTexts, isEmpty);
        expect(r.selectedIds(), {W369.reading});
      },
      variant: macOnly,
    );
  });

  group('failed removals', () {
    testWidgets(
      'a multi remove that fails on its second note keeps the first removed as one undo step brings the second back and shows the error and no toast',
      (tester) async {
        final r = await pumpWi369(tester);
        r.canvas.failWith = (op, noteId) =>
            op == 'remove' && noteId == W369.reading
            ? MemexException.fromC1('canvas remove', <String, Object?>{
                'code': 'internal',
                'message': 'disk full',
              })
            : null;
        final revision = r.revision;

        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();

        // Board order: Inbox zero habit goes first, Reading queue fails.
        expect(r.canvas.removes, [
          _wi369Rm(W369.inbox),
          _wi369Rm(W369.reading),
        ]);
        expect(r.nodeIds(), {W369.weekly, W369.reading, W369.q1});
        expect(r.edgeIds(), contains(W369.linkReading));
        expect(r.edgeIds(), isNot(contains(W369.linkInbox)));
        expect(r.revision, revision + 1, reason: 'one bump for the step');
        expect(r.toast, findsNothing);
        expect(r.snackBarTexts, hasLength(1));
        expect(r.snackBarTexts.single, contains('Could not remove'));
        expect(r.snackBarTexts.single, contains('disk full'));
        expect(r.selectedIds(), isEmpty);

        // The note that went is one step: Cmd Z adds just it back.
        r.canvas.failWith = null;
        await r.undo();
        expect(r.canvas.adds, hasLength(1));
        expect(r.canvas.adds.single.noteId, W369.inbox);
        expect(r.canvas.adds.single.x, W369.inboxAt.dx);
        expect(r.canvas.adds.single.y, W369.inboxAt.dy);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        await r.undo();
        expect(r.canvas.adds, hasLength(1), reason: 'only one step');
      },
      variant: macOnly,
    );

    testWidgets(
      'a remove that finds the vault unreachable brings the cards back with the unreachable snackbar only and records no step',
      (tester) async {
        final r = await pumpWi369(tester);
        r.canvas.failWith = (op, _) => op == 'remove'
            ? const VaultUnreachableException(
                serverName: 'work',
                mayHaveCommitted: false,
              )
            : null;
        final revision = r.revision;

        await r.click(W369.reading);
        await r.backspace();
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
        expect(r.edgeIds(), contains(W369.linkReading));
        expect(r.snackBarTexts, ["couldn't reach work. try again."]);
        expect(r.toast, findsNothing);
        expect(r.revision, revision, reason: 'nothing changed on the server');

        r.canvas.failWith = null;
        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.adds, isEmpty, reason: 'no step was recorded');
      },
      variant: macOnly,
    );
  });

  group('removed cards', () {
    testWidgets('a removed card can be dropped on the canvas again', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      final first = await r.dropGarden(const Offset(500, 300));
      await r.click(W369.garden);
      await r.backspace();
      await r.land();
      expect(r.nodeIds(), isNot(contains(W369.garden)));
      expect(r.canvas.removes, [_wi369Rm(W369.garden)]);

      final second = await r.dropGarden(const Offset(450, 250));
      expect(r.canvas.adds, hasLength(2));
      expect(r.canvas.adds[1].x, second.dx);
      expect(r.canvas.adds[1].y, second.dy);
      expect(second, isNot(first));
      expect(r.nodeIds(), contains(W369.garden));
      expect(r.layoutAt(W369.garden), second);
    }, variant: macOnly);
  });

  group('unsaved drags', () {
    testWidgets(
      'removing a card inside the persist debounce of its drag sends no move and no move failed snackbar',
      (tester) async {
        final r = await pumpWi369(tester);
        await _wi369DragNoWait(tester, r, W369.reading, const Offset(60, 40));

        // Inside the 200 ms debounce: the save is still pending.
        await r.backspace();
        await tester.pump(wi89Debounce + const Duration(milliseconds: 50));
        await r.land();

        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.canvas.moves, isEmpty, reason: 'the save was cancelled');
        expect(r.snackBarTexts, isEmpty);
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.q1});
      },
      variant: macOnly,
    );

    testWidgets(
      'a card dragged then removed and dropped again shows at its new drop position',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.dropGarden(const Offset(500, 300));
        await r.drag(W369.garden, const Offset(-80, -60));
        await r.click(W369.garden);
        await r.backspace();
        await r.land();
        expect(r.nodeIds(), isNot(contains(W369.garden)));

        final again = await r.dropGarden(const Offset(450, 250));

        expect(r.nodeIds(), contains(W369.garden));
        expect(r.layoutAt(W369.garden), again);
      },
      variant: macOnly,
    );

    testWidgets(
      'a remove that fails brings the card back at its unsaved position and still saves it as a step',
      (tester) async {
        final r = await pumpWi369(tester);
        r.canvas.failWith = (op, _) => op == 'remove'
            ? MemexException.fromC1('canvas remove', <String, Object?>{
                'code': 'internal',
                'message': 'disk full',
              })
            : null;
        await _wi369DragNoWait(tester, r, W369.reading, const Offset(60, 40));
        final dragged = r.layoutAt(W369.reading);
        expect(dragged, isNot(W369.readingAt));

        await r.backspace();
        await r.land();
        expect(r.snackBarTexts.single, contains('disk full'));
        expect(r.nodeIds(), contains(W369.reading));
        expect(r.layoutAt(W369.reading), dragged, reason: 'unsaved position');

        // The save comes back with the card.
        await tester.pump(wi89Debounce + const Duration(milliseconds: 50));
        await r.land();
        expect(r.canvas.moves, hasLength(1));
        expect(
          Offset(r.canvas.moves.single.x, r.canvas.moves.single.y),
          dragged,
        );

        // And its step starts where the drag did.
        r.canvas.failWith = null;
        await tester.pump(const Duration(milliseconds: 350));
        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1].x, W369.readingAt.dx);
        expect(r.canvas.moves[1].y, W369.readingAt.dy);
      },
      variant: macOnly,
    );
  });

  group('saved drags', () {
    testWidgets(
      'a remove that fails after the drag was saved does not save the card again',
      (tester) async {
        final r = await pumpWi369(tester);
        final saved = await r.drag(W369.reading, const Offset(60, 40));
        expect(r.canvas.moves, hasLength(1));
        r.canvas.failWith = (op, _) => op == 'remove'
            ? MemexException.fromC1('canvas remove', <String, Object?>{
                'code': 'internal',
                'message': 'disk full',
              })
            : null;

        await r.click(W369.reading);
        await r.backspace();
        await r.land();
        await tester.pump(wi89Debounce + const Duration(milliseconds: 50));
        await r.land();

        expect(r.snackBarTexts.single, contains('disk full'));
        expect(r.canvas.moves, hasLength(1), reason: 'no second save');
        expect(r.nodeIds(), contains(W369.reading));
        expect(r.layoutAt(W369.reading), saved);
      },
      variant: macOnly,
    );
  });

  group('a tab switch during a remove', () {
    testWidgets(
      'switching tabs while a multi remove runs lets every remove land and records one step',
      (tester) async {
        final r = await pumpWi369(
          tester,
          tabs: const [CanvasTab(W369.board), CanvasTab(W369.other)],
        );
        r.canvas.holdRemoves = true;
        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        await r.backspace();
        await r.land();
        expect(r.canvas.heldRemoves, hasLength(1), reason: 'first in flight');

        r.tabsNotifier.setActive(1);
        await r.land();
        expect(r.view(), findsNothing, reason: 'the board unmounted');
        r.canvas.heldRemoves[0].complete();
        await r.land();
        expect(r.canvas.heldRemoves, hasLength(2), reason: 'second was sent');
        r.canvas.heldRemoves[1].complete();
        await r.land();

        expect(r.canvas.removes, [
          _wi369Rm(W369.inbox),
          _wi369Rm(W369.reading),
        ]);
        expect(r.revision, 1, reason: 'one bump for the step');
        expect(r.snackBarTexts, isEmpty);
        final steps = r.container
            .read(canvasUndoProvider(W369.board))
            .undoSteps;
        expect(steps, hasLength(1));
        expect((steps.single as CanvasRemoveStep).placements, hasLength(2));

        // Back on the board both cards are gone and Cmd Z brings them back.
        r.tabsNotifier.setActive(0);
        await r.land();
        expect(r.nodeIds(), {W369.weekly, W369.q1});
        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.adds, hasLength(2));
        expect(r.nodeIds(), {W369.weekly, W369.inbox, W369.reading, W369.q1});
      },
      variant: macOnly,
    );
  });

  group('buttons', () {
    testWidgets(
      'the node menu rows and the toast Undo are buttons with their labels, a tap action and no children',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final r = await pumpWi369(tester);
        await r.rightClick(W369.reading);

        for (final (finder, label) in [
          (r.menuOpen, 'Open note'),
          (r.menuRemove, 'Remove from canvas'),
        ]) {
          final node = tester.getSemantics(finder);
          final data = node.getSemanticsData();
          expect(data.label, label);
          expect(data.flagsCollection.isButton, isTrue, reason: label);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
          expect(node.childrenCount, 0, reason: '$label is a leaf');
        }

        // A screen reader's tap runs the row.
        tester.semantics.performAction(
          find.semantics.byLabel('Remove from canvas'),
          SemanticsAction.tap,
        );
        await r.land();
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);

        expect(r.toast, findsOneWidget);
        final undo = tester.getSemantics(r.toastUndo);
        final data = undo.getSemanticsData();
        expect(data.label, 'Undo');
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(undo.childrenCount, 0, reason: 'Undo is a leaf');
        tester.semantics.performAction(
          find.semantics.byLabel('Undo'),
          SemanticsAction.tap,
        );
        await r.land();
        expect(r.canvas.adds, hasLength(1));
        expect(r.nodeIds(), contains(W369.reading));
        semantics.dispose();
      },
      variant: macOnly,
    );

    testWidgets(
      'Enter activates the focused node menu row and the focused toast Undo and the focused row is highlighted',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.rightClick(W369.reading);
        Color? fill(Finder row) => tester
            .widgetList<Container>(
              find.descendant(of: row, matching: find.byType(Container)),
            )
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .first
            .color;
        expect(fill(r.menuRemove), isNull, reason: 'not focused, not hovered');

        // A key press puts the focus manager in keyboard (traditional)
        // highlight mode, as a user tabbing to the row would.
        await r.press(LogicalKeyboardKey.shiftLeft);

        Focus.of(
          tester.element(
            find.descendant(
              of: r.menuRemove,
              matching: find.byType(GestureDetector),
            ),
          ),
        ).requestFocus();
        await tester.pump();
        await tester.pump();
        expect(fill(r.menuRemove), OmColors.surface4, reason: 'focus fill');
        expect(fill(r.menuOpen), isNull, reason: 'the other row is not lit');

        await r.press(LogicalKeyboardKey.enter);
        await r.land();
        expect(r.canvas.removes, [_wi369Rm(W369.reading)]);
        expect(r.menu, findsNothing);

        expect(r.toast, findsOneWidget);
        Focus.of(tester.element(r.toastUndo)).requestFocus();
        await tester.pump();
        await r.press(LogicalKeyboardKey.enter);
        await r.land();
        expect(r.canvas.adds, hasLength(1));
        expect(r.nodeIds(), contains(W369.reading));
      },
      variant: macOnly,
    );

    testWidgets(
      'Enter on the focused Open note row opens the note like a double click',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.rightClick(W369.reading);
        Focus.of(
          tester.element(
            find.descendant(
              of: r.menuOpen,
              matching: find.byType(GestureDetector),
            ),
          ),
        ).requestFocus();
        await tester.pump();

        await r.press(LogicalKeyboardKey.enter);
        await r.land();

        expect(r.tabs.navigated, [
          const CanvasTab(W369.board, zoomedNoteId: W369.reading),
        ]);
        expect(r.canvas.writeCount, 0);
      },
      variant: macOnly,
    );
  });

  group('the toast', () {
    testWidgets('a move after a remove ends the toast', (tester) async {
      final r = await pumpWi369(tester);
      await r.click(W369.reading);
      await r.backspace();
      await r.land();
      expect(r.toast, findsOneWidget);

      await r.drag(W369.inbox, const Offset(200, 120));
      expect(r.toast, findsNothing);
    }, variant: macOnly);

    testWidgets('a drop after a remove ends the toast', (tester) async {
      final r = await pumpWi369(tester);
      await r.click(W369.reading);
      await r.backspace();
      await r.land();
      expect(r.toast, findsOneWidget);

      await r.dropGarden(const Offset(500, 300));
      expect(r.toast, findsNothing);
    }, variant: macOnly);

    testWidgets(
      'Cmd Z after a remove ends the toast and Shift Cmd Z leaves none',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.backspace();
        await r.land();
        expect(r.toast, findsOneWidget);

        await r.undo();
        expect(r.toast, findsNothing);
        expect(r.canvas.adds, hasLength(1));

        await r.redo();
        expect(r.toast, findsNothing);
        expect(r.canvas.removes, hasLength(2));
      },
      variant: macOnly,
    );

    testWidgets(
      'a second remove replaces the toast and restarts its six seconds',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.backspace();
        await r.land();
        await tester.pump(const Duration(seconds: 4));
        expect(r.toast, findsOneWidget);

        await r.click(W369.inbox);
        await r.backspace();
        await r.land();
        expect(r.textIn(r.toast), startsWith('Removed “Inbox zero habit”'));

        // 4 s after the second remove the first remove's 6 s are long over.
        await tester.pump(const Duration(seconds: 4));
        expect(r.toast, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        expect(r.toast, findsNothing);
      },
      variant: macOnly,
    );
  });
}
