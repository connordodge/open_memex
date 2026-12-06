// WI #369 (B7, Spec #349 R85, TD10, TD13; ruling D11): the contracts of
// canvas undo and redo the first tests leave unpinned.
// - Cmd Z on an empty history sends nothing and says nothing.
// - Several drags of one card inside one persist debounce are one step; a
//   drag that ends where it began is no step.
// - A replay that fails with anything but not_found shows
//   `Could not undo: <error>` (`Could not redo: ...`), puts the card back
//   where it was and keeps the step for the next Cmd Z.
// - Undoing the drop of a selected card takes it out of the selection and
//   leaves the rest of the selection alone.
// - On a hosted vault without canvas_edits the undo of a drop shows
//   `Update memex ...`, sends nothing and the card stays; a drag still
//   undoes. A replay refused with method_not_allowed or a non-C1 HTTP 405
//   shows the same snackbar, not `Could not undo`, and keeps the step.
// Every test runs on macOS (desktop only).
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../support/canvas_robot.dart' show wi89Debounce;
import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

Wi89Move _wi369Move(String noteId, Offset at) =>
    (canvasId: W369.board, noteId: noteId, x: at.dx, y: at.dy, zOrder: null);

Wi367Remove _wi369Rm(String noteId) => (canvasId: W369.board, noteId: noteId);

MemexException _wi369Internal(String operation) => MemexException.fromC1(
  operation,
  <String, Object?>{'code': 'internal', 'message': 'disk full'},
);

/// Presses [noteId]'s card, moves the pointer by each of [steps] in turn
/// and lets go, without waiting for the persist debounce.
Future<void> _wi369Gesture(
  WidgetTester tester,
  Wi369Rig r,
  String noteId,
  List<Offset> steps,
) async {
  final gesture = await tester.startGesture(
    tester.getCenter(r.node(noteId)),
    kind: PointerDeviceKind.mouse,
  );
  for (final step in steps) {
    await gesture.moveBy(step);
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
}

/// Waits out the snackbar's slide in, its 4 s and its slide out.
Future<void> _wi369DismissSnackBar(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 2));
  }
}

void main() {
  group('empty history', () {
    testWidgets(
      'Cmd Z and Shift Cmd Z with nothing to undo send nothing and show nothing',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.clickEmpty();
        final revision = r.revision;

        await r.undo();
        await r.redo();

        expect(r.canvas.writeCount, 0);
        expect(r.snackBarTexts, isEmpty);
        expect(r.revision, revision);
      },
      variant: macOnly,
    );
  });

  group('move steps', () {
    testWidgets(
      'two drags of one card inside one persist debounce are one undo step',
      (tester) async {
        final r = await pumpWi369(tester);
        await _wi369Gesture(tester, r, W369.reading, const [
          Offset(30, 0),
          Offset(40, 0),
        ]);
        await tester.pump(const Duration(milliseconds: 50));
        await _wi369Gesture(tester, r, W369.reading, const [
          Offset(0, 30),
          Offset(0, 40),
        ]);
        await tester.pump(wi89Debounce + const Duration(milliseconds: 10));
        await r.land();
        await tester.pump(const Duration(milliseconds: 350));
        expect(r.canvas.moves, hasLength(1), reason: 'one write for both');
        final end = Offset(r.canvas.moves.single.x, r.canvas.moves.single.y);
        expect(end, isNot(W369.readingAt));

        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
        await r.undo();
        expect(r.canvas.writeCount, 2, reason: 'one step only');

        await r.redo();
        expect(r.canvas.moves[2], _wi369Move(W369.reading, end));
      },
      variant: macOnly,
    );

    testWidgets(
      'a drag that ends where it began is written but is no undo step',
      (tester) async {
        final r = await pumpWi369(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(r.node(W369.reading)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(70, 0));
        await tester.pump();
        // Back to the exact start, whatever the first move counted.
        await gesture.moveBy(W369.readingAt - r.layoutAt(W369.reading));
        await tester.pump();
        expect(r.layoutAt(W369.reading), W369.readingAt);
        await gesture.up();
        await tester.pump();
        await tester.pump(wi89Debounce + const Duration(milliseconds: 10));
        await r.land();
        await tester.pump(const Duration(milliseconds: 350));
        expect(r.canvas.moves, hasLength(1), reason: 'the drag was persisted');

        await r.clickEmpty();
        await r.undo();
        expect(r.canvas.writeCount, 1, reason: 'no step to undo');
        expect(r.snackBarTexts, isEmpty);
      },
      variant: macOnly,
    );
  });

  group('replays that fail', () {
    testWidgets(
      'an undo and a redo that fail with another error show it put the card back and keep the step',
      (tester) async {
        final r = await pumpWi369(tester);
        final q = await r.drag(W369.reading, const Offset(100, 150));
        final revision = r.revision;
        r.canvas.failWith = (op, _) =>
            op == 'move' ? _wi369Internal('canvas move') : null;

        await r.undo();
        expect(r.canvas.moves, hasLength(2), reason: 'the replay was tried');
        expect(r.snackBarTexts, hasLength(1));
        expect(r.snackBarTexts.single, startsWith('Could not undo'));
        expect(r.snackBarTexts.single, contains('disk full'));
        expect(r.layoutAt(W369.reading), q, reason: 'the card is back');
        expect(r.revision, revision + 1);

        // The step is still there: the next Cmd Z replays it.
        r.canvas.failWith = null;
        await _wi369DismissSnackBar(tester);
        await r.undo();
        expect(r.canvas.moves, hasLength(3));
        expect(r.canvas.moves[2], _wi369Move(W369.reading, W369.readingAt));
        expect(r.layoutAt(W369.reading), W369.readingAt);
        expect(r.snackBarTexts, isEmpty);

        // And redo fails the same way.
        r.canvas.failWith = (op, _) =>
            op == 'move' ? _wi369Internal('canvas move') : null;
        await r.redo();
        expect(r.canvas.moves, hasLength(4));
        expect(r.snackBarTexts, hasLength(1));
        expect(r.snackBarTexts.single, startsWith('Could not redo'));
        expect(r.layoutAt(W369.reading), W369.readingAt);

        r.canvas.failWith = null;
        await _wi369DismissSnackBar(tester);
        await r.redo();
        expect(r.canvas.moves, hasLength(5));
        expect(r.canvas.moves[4], _wi369Move(W369.reading, q));
        expect(r.layoutAt(W369.reading), q);
      },
      variant: macOnly,
    );
  });

  group('older hosted servers', () {
    testWidgets(
      'on a hosted vault without canvas_edits Cmd Z after a drop shows the update memex snackbar sends no remove and keeps the card',
      (tester) async {
        final r = await pumpWi369(tester, vault: wi369Hosted);
        await r.dropGarden(const Offset(500, 300));
        expect(r.canvas.adds, hasLength(1), reason: 'a drop still works');
        final revision = r.revision;

        await r.undo();

        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.canvas.removes, isEmpty);
        expect(r.nodeIds(), contains(W369.garden));
        expect(r.revision, revision, reason: 'nothing was sent');
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault listing canvas_edits Cmd Z after a drop removes the card',
      (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'canvas_edits'},
        );
        await r.dropGarden(const Offset(500, 300));

        await r.undo();

        expect(r.canvas.removes, [_wi369Rm(W369.garden)]);
        expect(r.nodeIds(), isNot(contains(W369.garden)));
        expect(r.snackBarTexts, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a hosted vault without canvas_edits Cmd Z after a drag still moves the card back',
      (tester) async {
        final r = await pumpWi369(tester, vault: wi369Hosted);
        await r.drag(W369.reading, const Offset(100, 150));

        await r.undo();

        expect(r.canvas.moves, hasLength(2));
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
        expect(r.layoutAt(W369.reading), W369.readingAt);
        expect(r.snackBarTexts, isEmpty);
      },
      variant: macOnly,
    );

    for (final refusal in <(String, Object Function())>[
      (
        'an undo refused with method_not_allowed shows the update memex snackbar not the could not undo error and keeps the step',
        () => MemexException.fromC1('canvas remove', <String, Object?>{
          'code': 'method_not_allowed',
          'message': 'Method Not Allowed',
        }),
      ),
      (
        'an undo refused with a non C1 HTTP 405 shows the update memex snackbar not the could not undo error and keeps the step',
        () => HostedStatusException('canvas remove', 405),
      ),
    ]) {
      testWidgets(refusal.$1, (tester) async {
        final r = await pumpWi369(
          tester,
          vault: wi369Hosted,
          features: const {'canvas_edits'},
        );
        await r.dropGarden(const Offset(500, 300));
        r.canvas.failWith = (op, _) => op == 'remove' ? refusal.$2() : null;

        await r.undo();

        expect(r.canvas.removes, [_wi369Rm(W369.garden)], reason: 'tried');
        expect(r.snackBarTexts, [wi369UpdateText]);
        expect(r.nodeIds(), contains(W369.garden), reason: 'card is back');

        // The step is still on the stack: the next Cmd Z replays it.
        r.canvas.failWith = null;
        await _wi369DismissSnackBar(tester);
        await r.undo();
        expect(r.canvas.removes, hasLength(2));
        expect(r.nodeIds(), isNot(contains(W369.garden)));
        expect(r.snackBarTexts, isEmpty);
      }, variant: macOnly);
    }
  });

  group('selection', () {
    testWidgets(
      'undoing a drop takes the dropped card out of the selection and keeps the others',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.dropGarden(const Offset(500, 300));
        await r.click(W369.garden);
        await r.pause();
        await r.shiftClick(W369.reading);
        expect(r.selectedIds(), {W369.garden, W369.reading});

        await r.undo();
        expect(r.nodeIds(), isNot(contains(W369.garden)));
        expect(r.selectedIds(), {W369.reading});
        expect(r.chip, findsNothing);
      },
      variant: macOnly,
    );
  });

  group('the edge inspector', () {
    testWidgets(
      'a press on the edge inspector away from its label field hands the keys back to the canvas',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.drag(W369.reading, const Offset(100, 150));
        await r.robot().selectEdge(r.container, W369.linkReading);
        await tester.tap(r.labelField);
        await tester.pump();
        await tester.enterText(r.labelField, 'ties');
        await tester.pump();

        // The padding of the inspector card: no field, no button.
        await tester.tapAt(
          tester.getTopLeft(r.inspector) + const Offset(4, 4),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await r.undo();

        expect(r.canvas.moves, hasLength(2), reason: 'Cmd Z undid the drag');
        expect(r.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
        expect(r.labelText, 'ties', reason: 'the field was not undone');
      },
      variant: macOnly,
    );
  });
}
