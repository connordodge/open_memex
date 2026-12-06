// WI #369 (B7, Spec #349 R85, TD10; ruling D11): the per-canvas undo stack
// in app/lib/src/state/canvas_undo.dart.
//
// API under test:
//   canvasUndoProvider(canvasId)  NotifierProvider family of
//                                 CanvasUndoNotifier / CanvasUndoHistory.
//   record(step)                  pushes a CanvasMoveStep / CanvasAddStep /
//                                 CanvasRemoveStep and clears redo.
//   undo() / redo()               replay the inverse / the step through
//                                 VaultAccess.canvas (moveNode,
//                                 removeFromCanvas, addToCanvas) and report a
//                                 CanvasUndoOutcome: nothing (empty stack),
//                                 applied, or gone (the replay failed with
//                                 not_found; the step is dropped).
// The history is in memory, kept while a tab shows the canvas (zoomed or
// not, active or not) and dropped when the canvas's last tab closes.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/canvas_undo.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/fake_memex_cli.dart';

const _wi369Note = NoteTab('n-369-note');

class _Wi369Undo {
  _Wi369Undo(this.container, this.canvas, this.store);
  final ProviderContainer container;
  final Wi369Canvas canvas;
  final UiStateStore store;

  CanvasUndoNotifier of([String canvasId = W369.board]) =>
      container.read(canvasUndoProvider(canvasId).notifier);
  CanvasUndoHistory history([String canvasId = W369.board]) =>
      container.read(canvasUndoProvider(canvasId));
  TabsNotifier get tabs => container.read(tabsProvider.notifier);
}

/// A container on a local vault whose canvas domain is a live
/// [Wi369Canvas], with [tabs] open (the first active), listening to the
/// undo providers of [W369.board] and [W369.other] so only the tabs decide
/// their lifetime.
_Wi369Undo _wi369Container({
  List<WorkspaceTab> tabs = const [
    CanvasTab(W369.board),
    CanvasTab(W369.other),
  ],
}) {
  final canvas = wi369Canvas();
  final cli = FakeMemexCli();
  final dir = Directory.systemTemp.createTempSync('om369s');
  final store = UiStateStore(vaultPath: dir.path);
  final container = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => wi369Vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(cli),
      vaultAccessProvider.overrideWith(
        (ref) => LocalVaultAccess(
          vaultPath: '/vaults/My Vault',
          cli: cli,
          canvas: canvas,
        ),
      ),
      tabsProvider.overrideWith((ref) {
        final n = TabsNotifier(
          store: store,
          onPersistedSelection: (_) {},
          isNewTabModifierPressed: () => false,
        );
        for (final t in tabs) {
          n.openOrFocus(t);
        }
        n.setActive(0);
        return n;
      }),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await store.flush();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  container.read(tabsProvider);
  container.listen(canvasUndoProvider(W369.board), (_, _) {});
  container.listen(canvasUndoProvider(W369.other), (_, _) {});
  return _Wi369Undo(container, canvas, store);
}

/// A move of Reading queue by (100, 150) that already happened on the board.
CanvasMoveStep _wi369MovedReading(Wi369Canvas canvas) {
  final to = W369.readingAt + const Offset(100, 150);
  canvas.place(W369.board, W369.reading, to);
  return CanvasMoveStep(noteId: W369.reading, from: W369.readingAt, to: to);
}

/// A move of Inbox zero habit by (200, 120) that already happened.
CanvasMoveStep _wi369MovedInbox(Wi369Canvas canvas) {
  final to = W369.inboxAt + const Offset(200, 120);
  canvas.place(W369.board, W369.inbox, to);
  return CanvasMoveStep(noteId: W369.inbox, from: W369.inboxAt, to: to);
}

Wi89Move _wi369Move(String noteId, Offset at) =>
    (canvasId: W369.board, noteId: noteId, x: at.dx, y: at.dy, zOrder: null);

void main() {
  group('replays', () {
    test('undo of a move step sends one moveNode to its start and redo sends one moveNode to its end', () async {
      final u = _wi369Container();
      final step = _wi369MovedReading(u.canvas);
      u.of().record(step);

      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves, [_wi369Move(W369.reading, W369.readingAt)]);
      expect(u.canvas.placedAt(W369.board, W369.reading), W369.readingAt);

      expect(await u.of().redo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves, hasLength(2));
      expect(u.canvas.moves[1], _wi369Move(W369.reading, step.to));
      expect(u.canvas.adds, isEmpty);
      expect(u.canvas.removes, isEmpty);
    });

    test('undo of an add step removes the note and redo adds it back at the same x and y', () async {
      final u = _wi369Container();
      final at = W369.q1At + const Offset(300, 40);
      u.canvas.place(W369.board, W369.garden, at);
      u.of().record(CanvasAddStep(noteId: W369.garden, at: at));

      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.removes, [(canvasId: W369.board, noteId: W369.garden)]);
      expect(u.canvas.placedAt(W369.board, W369.garden), isNull);

      expect(await u.of().redo(), CanvasUndoOutcome.applied);
      expect(u.canvas.adds, [
        (canvasId: W369.board, noteId: W369.garden, x: at.dx, y: at.dy),
      ]);
      expect(u.canvas.placedAt(W369.board, W369.garden), at);
      expect(u.canvas.moves, isEmpty);
    });

    test('undo of a remove step adds every note back at its former x and y and redo removes them all', () async {
      final u = _wi369Container();
      final placements = [
        CanvasPlacement(
          noteId: W369.reading,
          x: W369.readingAt.dx,
          y: W369.readingAt.dy,
        ),
        CanvasPlacement(
          noteId: W369.inbox,
          x: W369.inboxAt.dx,
          y: W369.inboxAt.dy,
        ),
      ];
      u.canvas
        ..unplace(W369.board, W369.reading)
        ..unplace(W369.board, W369.inbox);
      u.of().record(CanvasRemoveStep(placements));

      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.adds, hasLength(2));
      expect(
        u.canvas.adds,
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
      expect(u.canvas.placedAt(W369.board, W369.reading), W369.readingAt);
      expect(u.canvas.placedAt(W369.board, W369.inbox), W369.inboxAt);

      expect(await u.of().redo(), CanvasUndoOutcome.applied);
      expect(u.canvas.removes, hasLength(2));
      expect(
        u.canvas.removes,
        containsAll([
          (canvasId: W369.board, noteId: W369.reading),
          (canvasId: W369.board, noteId: W369.inbox),
        ]),
      );
      expect(u.canvas.placedAt(W369.board, W369.reading), isNull);

      // One step: nothing more to undo after it.
      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(await u.of().undo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.adds, hasLength(4));
    });
  });

  group('stacks', () {
    test(
      'undo and redo on empty stacks send nothing and report nothing',
      () async {
        final u = _wi369Container();
        expect(await u.of().undo(), CanvasUndoOutcome.nothing);
        expect(await u.of().redo(), CanvasUndoOutcome.nothing);
        expect(u.canvas.writeCount, 0);

        u.of().record(_wi369MovedReading(u.canvas));
        expect(await u.of().redo(), CanvasUndoOutcome.nothing);
        expect(u.canvas.writeCount, 0, reason: 'a fresh step has no redo');
        expect(await u.of().undo(), CanvasUndoOutcome.applied);
        expect(await u.of().undo(), CanvasUndoOutcome.nothing);
        expect(u.canvas.writeCount, 1);
      },
    );

    test('the history lists undo and redo steps oldest first and undo moves the newest step to redo', () async {
      final u = _wi369Container();
      final first = _wi369MovedReading(u.canvas);
      final second = _wi369MovedInbox(u.canvas);
      u.of().record(first);
      u.of().record(second);
      expect(u.history().undoSteps, [first, second]);
      expect(u.history().redoSteps, isEmpty);

      await u.of().undo();
      expect(u.history().undoSteps, [first]);
      expect(u.history().redoSteps, [second]);

      await u.of().redo();
      expect(u.history().undoSteps, [first, second]);
      expect(u.history().redoSteps, isEmpty);
    });

    test('recording a step after an undo clears the redo stack', () async {
      final u = _wi369Container();
      u.of().record(_wi369MovedReading(u.canvas));
      await u.of().undo();
      expect(u.canvas.moves, hasLength(1));

      final second = _wi369MovedInbox(u.canvas);
      u.of().record(second);
      expect(u.history().redoSteps, isEmpty);
      expect(await u.of().redo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.moves, hasLength(1));

      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves[1], _wi369Move(W369.inbox, W369.inboxAt));
    });
  });

  group('steps that can no longer apply', () {
    test('an undo whose replay fails with not_found reports gone and drops the step so the next undo replays the step before it', () async {
      final u = _wi369Container();
      final first = _wi369MovedReading(u.canvas);
      u.of().record(first);
      u.of().record(_wi369MovedInbox(u.canvas));
      // Inbox zero habit left the board elsewhere: its move answers
      // not_found.
      u.canvas.unplace(W369.board, W369.inbox);

      expect(await u.of().undo(), CanvasUndoOutcome.gone);
      expect(u.canvas.moves, hasLength(1), reason: 'the replay was tried');
      expect(u.history().undoSteps, [first]);
      expect(u.history().redoSteps, isEmpty, reason: 'dropped, not redoable');

      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
      expect(await u.of().redo(), CanvasUndoOutcome.applied);
      expect(await u.of().redo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.moves, hasLength(3));
    });

    test('a redo whose replay fails with not_found because the canvas is gone reports gone and drops the step', () async {
      final u = _wi369Container();
      u.canvas.place(W369.board, W369.garden, const Offset(400, 300));
      u.of().record(
        const CanvasAddStep(noteId: W369.garden, at: Offset(400, 300)),
      );
      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      u.canvas.dropBoard(W369.board);

      expect(await u.of().redo(), CanvasUndoOutcome.gone);
      expect(u.canvas.adds, hasLength(1), reason: 'the replay was tried');
      expect(u.history().undoSteps, isEmpty);
      expect(u.history().redoSteps, isEmpty);
      expect(await u.of().undo(), CanvasUndoOutcome.nothing);
      expect(await u.of().redo(), CanvasUndoOutcome.nothing);
    });

    test('an undo that fails with not_found because the note is gone reports gone for an add back of a removed note', () async {
      final u = _wi369Container();
      u.canvas.unplace(W369.board, W369.q1);
      u.of().record(
        CanvasRemoveStep([
          CanvasPlacement(noteId: W369.q1, x: W369.q1At.dx, y: W369.q1At.dy),
        ]),
      );
      u.canvas.titles.remove(W369.q1);

      expect(await u.of().undo(), CanvasUndoOutcome.gone);
      expect(u.history().undoSteps, isEmpty);
      expect(u.history().redoSteps, isEmpty);
    });
  });

  group('scope', () {
    test('each canvas keeps its own undo history', () async {
      final u = _wi369Container();
      u.of(W369.board).record(_wi369MovedReading(u.canvas));

      expect(await u.of(W369.other).undo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.writeCount, 0);
      expect(u.history(W369.other).undoSteps, isEmpty);

      expect(await u.of(W369.board).undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves.single.canvasId, W369.board);
    });

    test('closing the last tab of a canvas drops its undo history and a reopened tab starts empty', () async {
      final u = _wi369Container(
        tabs: const [CanvasTab(W369.board), _wi369Note],
      );
      u.of().record(_wi369MovedReading(u.canvas));
      expect(u.history().undoSteps, hasLength(1));

      u.tabs.closeAt(0);
      u.tabs.openOrFocus(const CanvasTab(W369.board));

      expect(u.history().undoSteps, isEmpty);
      expect(await u.of().undo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.writeCount, 0);
    });

    test(
      'closing one of two tabs on a canvas keeps its undo history',
      () async {
        final u = _wi369Container(
          tabs: const [CanvasTab(W369.board), _wi369Note],
        );
        u.tabs
          ..setActive(1)
          ..navigate(const CanvasTab(W369.board));
        expect(u.container.read(tabsProvider).tabs, const [
          CanvasTab(W369.board),
          CanvasTab(W369.board),
        ]);
        u.of().record(_wi369MovedReading(u.canvas));

        u.tabs.closeAt(0);

        expect(await u.of().undo(), CanvasUndoOutcome.applied);
        expect(u.canvas.moves.single.noteId, W369.reading);
      },
    );

    test('zooming a canvas tab into a note and switching tabs keep its undo history', () async {
      final u = _wi369Container(
        tabs: const [CanvasTab(W369.board), _wi369Note],
      );
      u.of().record(_wi369MovedReading(u.canvas));

      u.tabs.navigate(const CanvasTab(W369.board, zoomedNoteId: W369.reading));
      u.tabs.setActive(1);
      u.tabs.setActive(0);
      u.tabs.back();

      expect(u.history().undoSteps, hasLength(1));
      expect(await u.of().undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves.single.noteId, W369.reading);
    });
  });
}
