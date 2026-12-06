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
// Every test runs on macOS (desktop only).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/vault_access/errors.dart';

import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

Wi367Remove _wi369Rm(String noteId) => (canvasId: W369.board, noteId: noteId);

void main() {
  group('refused removals', () {
    testWidgets(
      'holding Backspace on a hosted vault without canvas_edits shows the update memex snackbar once',
      (tester) async {
        final r = await pumpWi369(tester, vault: wi369Hosted);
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
        await tester.pump();
        expect(r.snackBarTexts, [wi369UpdateText]);

        // The repeats queued nothing behind it.
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 3));
        }
        expect(r.snackBarTexts, isEmpty);
        expect(r.canvas.removes, isEmpty);
        expect(r.selectedIds(), {W369.reading}, reason: 'still selected');
      },
      variant: macOnly,
    );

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
