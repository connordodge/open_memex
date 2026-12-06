// WI #369 (B7, Spec #349 R85, TD10; ruling D11): the contracts of
// canvasUndoProvider the first state tests leave unpinned.
// - A vault without write access replays nothing and keeps its steps.
// - A replay that fails with anything but not_found rethrows, bumps the
//   revision once (earlier writes of the step may have landed) and puts the
//   step back where it was, so the next try replays it.
// - A step of several writes goes on after one of them fails with not_found
//   and still reports gone.
// - Every replay that sends a write bumps the revision once; an empty stack
//   sends nothing and bumps nothing.
// - The history belongs to one vault: another vault drops it, an equal
//   vault ref keeps it, and a write that ends after a drop (a replay, or a
//   step recorded with a stale epoch) changes nothing in it.
// - Where the server lacks canvas_edits the undo of an add and the redo of a
//   remove send nothing, report unsupported and keep the step.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_edit_support.dart';
import 'package:open_memex_app/src/state/canvas_undo.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/canvas_seeds.dart';
import '../support/canvas_wi369.dart';
import '../support/fake_memex_cli.dart';

/// Whether the fake server lists canvas_edits; a test flips it.
final _wi369EditsSupported = StateProvider<bool>((_) => true);

class _Wi369Edges {
  _Wi369Edges(this.container, this.canvas);
  final ProviderContainer container;
  final Wi369Canvas canvas;

  set supported(bool value) =>
      container.read(_wi369EditsSupported.notifier).state = value;

  void switchVault(VaultRef? vault) =>
      container.read(currentVaultProvider.notifier).state = vault;

  TabsNotifier get tabs => container.read(tabsProvider.notifier);

  CanvasUndoNotifier get undo =>
      container.read(canvasUndoProvider(W369.board).notifier);
  CanvasUndoHistory get history =>
      container.read(canvasUndoProvider(W369.board));
  int get revision => container.read(vaultRevisionProvider);
}

/// A local vault over a live [Wi369Canvas] with the board's tab open; with
/// [canWrite] false it has no CLI, so `VaultAccess.canWrite` is false.
_Wi369Edges _wi369Edges({bool canWrite = true, bool supported = true}) {
  final canvas = wi369Canvas();
  final cli = FakeMemexCli();
  final dir = Directory.systemTemp.createTempSync('om369e');
  final store = UiStateStore(vaultPath: dir.path);
  final container = ProviderContainer(
    overrides: [
      _wi369EditsSupported.overrideWith((_) => supported),
      canvasEditsSupportedProvider.overrideWith(
        (ref) => ref.watch(_wi369EditsSupported),
      ),
      currentVaultProvider.overrideWith((_) => wi369Vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(canWrite ? cli : null),
      vaultAccessProvider.overrideWith(
        (ref) => LocalVaultAccess(
          vaultPath: '/vaults/My Vault',
          cli: canWrite ? cli : null,
          canvas: canvas,
        ),
      ),
      tabsProvider.overrideWith((ref) {
        final n = TabsNotifier(
          store: store,
          onPersistedSelection: (_) {},
          isNewTabModifierPressed: () => false,
        );
        n.openOrFocus(const CanvasTab(W369.board));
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
  return _Wi369Edges(container, canvas);
}

MemexException _wi369Internal(String operation) => MemexException.fromC1(
  operation,
  <String, Object?>{'code': 'internal', 'message': 'disk full'},
);

CanvasMoveStep _wi369ReadingMoved(Wi369Canvas canvas) {
  final to = W369.readingAt + const Offset(100, 150);
  canvas.place(W369.board, W369.reading, to);
  return CanvasMoveStep(noteId: W369.reading, from: W369.readingAt, to: to);
}

Wi89Move _wi369Move(String noteId, Offset at) =>
    (canvasId: W369.board, noteId: noteId, x: at.dx, y: at.dy, zOrder: null);

void main() {
  group('write access', () {
    test(
      'a vault without write access replays nothing and keeps its steps',
      () async {
        final u = _wi369Edges(canWrite: false);
        final step = _wi369ReadingMoved(u.canvas);
        u.undo.record(step);

        expect(await u.undo.undo(), CanvasUndoOutcome.nothing);
        expect(u.history.undoSteps, [step], reason: 'not popped');
        expect(u.canvas.writeCount, 0);
        expect(u.revision, 0);
        expect(await u.undo.redo(), CanvasUndoOutcome.nothing);
      },
    );
  });

  group('failed replays', () {
    test('an undo that fails with another error rethrows bumps the revision once and keeps the step for the next try', () async {
      final u = _wi369Edges();
      final step = _wi369ReadingMoved(u.canvas);
      u.undo.record(step);
      u.canvas.failWith = (op, _) =>
          op == 'move' ? _wi369Internal('canvas move') : null;
      final revision = u.revision;

      await expectLater(u.undo.undo(), throwsA(isA<MemexException>()));
      expect(u.canvas.moves, hasLength(1), reason: 'the replay was tried');
      expect(u.revision, revision + 1);
      expect(u.history.undoSteps, [step], reason: 'back on the undo stack');
      expect(u.history.redoSteps, isEmpty);

      u.canvas.failWith = null;
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.moves[1], _wi369Move(W369.reading, W369.readingAt));
      expect(u.history.undoSteps, isEmpty);
      expect(u.history.redoSteps, [step]);
      expect(u.revision, revision + 2);
    });

    test('a redo that fails with another error rethrows and keeps the step on the redo stack', () async {
      final u = _wi369Edges();
      final step = _wi369ReadingMoved(u.canvas);
      u.undo.record(step);
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      u.canvas.failWith = (op, _) =>
          op == 'move' ? _wi369Internal('canvas move') : null;
      final revision = u.revision;

      await expectLater(u.undo.redo(), throwsA(isA<MemexException>()));
      expect(u.revision, revision + 1);
      expect(u.history.redoSteps, [step], reason: 'back on the redo stack');
      expect(u.history.undoSteps, isEmpty);

      u.canvas.failWith = null;
      expect(await u.undo.redo(), CanvasUndoOutcome.applied);
      expect(u.history.undoSteps, [step]);
      expect(u.history.redoSteps, isEmpty);
    });

    test('a step of several writes goes on after one fails with not_found and reports gone', () async {
      final u = _wi369Edges();
      u.canvas
        ..unplace(W369.board, W369.inbox)
        ..unplace(W369.board, W369.reading);
      // Inbox zero habit is gone for good; Reading queue can come back.
      u.canvas.titles.remove(W369.inbox);
      u.undo.record(
        CanvasRemoveStep([
          CanvasPlacement(
            noteId: W369.inbox,
            x: W369.inboxAt.dx,
            y: W369.inboxAt.dy,
          ),
          CanvasPlacement(
            noteId: W369.reading,
            x: W369.readingAt.dx,
            y: W369.readingAt.dy,
          ),
        ]),
      );
      final revision = u.revision;

      expect(await u.undo.undo(), CanvasUndoOutcome.gone);
      expect(u.canvas.adds, hasLength(2), reason: 'both were tried');
      expect(u.canvas.placedAt(W369.board, W369.reading), W369.readingAt);
      expect(u.canvas.placedAt(W369.board, W369.inbox), isNull);
      expect(u.revision, revision + 1, reason: 'a write landed: refetch');
      expect(u.history.undoSteps, isEmpty);
      expect(u.history.redoSteps, isEmpty);
    });
  });

  group('revision', () {
    test('every replay that sends a write bumps the revision once and an empty stack bumps nothing', () async {
      final u = _wi369Edges();
      expect(await u.undo.undo(), CanvasUndoOutcome.nothing);
      expect(await u.undo.redo(), CanvasUndoOutcome.nothing);
      expect(u.revision, 0);

      u.undo.record(_wi369ReadingMoved(u.canvas));
      expect(u.revision, 0, reason: 'recording sends nothing');
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      expect(u.revision, 1);
      expect(await u.undo.redo(), CanvasUndoOutcome.applied);
      expect(u.revision, 2);
    });

    test(
      'a replay that fails with not_found still bumps the revision once',
      () async {
        final u = _wi369Edges();
        u.undo.record(_wi369ReadingMoved(u.canvas));
        u.canvas.unplace(W369.board, W369.reading);

        expect(await u.undo.undo(), CanvasUndoOutcome.gone);
        expect(u.revision, 1);
      },
    );
  });

  group('vault scope', () {
    test(
      'a switch to another vault drops the history and sends nothing',
      () async {
        final u = _wi369Edges();
        u.undo.record(_wi369ReadingMoved(u.canvas));

        u.switchVault(const LocalVaultRef('/vaults/Other Vault'));

        expect(u.history.undoSteps, isEmpty);
        expect(u.history.redoSteps, isEmpty);
        expect(await u.undo.undo(), CanvasUndoOutcome.nothing);
        expect(u.canvas.writeCount, 0);
      },
    );

    test('a switch to another vault drops the redo stack too', () async {
      final u = _wi369Edges();
      u.undo.record(_wi369ReadingMoved(u.canvas));
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      expect(u.history.redoSteps, hasLength(1));

      u.switchVault(const HostedVaultRef('srv-369', 'work'));

      expect(u.history.redoSteps, isEmpty);
      expect(await u.undo.redo(), CanvasUndoOutcome.nothing);
      expect(u.canvas.writeCount, 1, reason: 'only the first undo wrote');
    });

    test('a switch to an equal vault ref keeps the history', () async {
      final u = _wi369Edges();
      final step = _wi369ReadingMoved(u.canvas);
      u.undo.record(step);

      // Equal by value, a different instance.
      u.switchVault(LocalVaultRef(['/vaults/My', 'Vault'].join(' ')));

      expect(u.history.undoSteps, [step]);
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
    });

    test(
      'a replay that ends after the history was dropped puts no step back',
      () async {
        final u = _wi369Edges();
        u.canvas.place(W369.board, W369.garden, const Offset(300, 300));
        u.undo.record(
          const CanvasAddStep(noteId: W369.garden, at: Offset(300, 300)),
        );
        u.canvas.holdRemoves = true;

        final replay = u.undo.undo();
        await pumpEventQueue();
        expect(u.canvas.heldRemoves, hasLength(1), reason: 'the remove runs');

        u.switchVault(const LocalVaultRef('/vaults/Other Vault'));
        u.canvas.heldRemoves.single.complete();

        expect(await replay, CanvasUndoOutcome.applied);
        expect(u.history.undoSteps, isEmpty);
        expect(u.history.redoSteps, isEmpty, reason: 'not refilled');
      },
    );

    test(
      'a replay that fails after the history was dropped puts no step back',
      () async {
        final u = _wi369Edges();
        u.canvas.place(W369.board, W369.garden, const Offset(300, 300));
        u.undo.record(
          const CanvasAddStep(noteId: W369.garden, at: Offset(300, 300)),
        );
        u.canvas
          ..holdRemoves = true
          ..failWith = (op, _) =>
              op == 'remove' ? _wi369Internal('canvas remove') : null;

        final failed = expectLater(
          u.undo.undo(),
          throwsA(isA<MemexException>()),
        );
        await pumpEventQueue();
        u.tabs.closeAt(0);
        u.canvas.heldRemoves.single.complete();
        await failed;

        expect(u.history.undoSteps, isEmpty, reason: 'not refilled');
        expect(u.history.redoSteps, isEmpty);
      },
    );

    test(
      'a step recorded with an epoch read before a drop records nothing',
      () {
        final u = _wi369Edges();
        final step = _wi369ReadingMoved(u.canvas);
        final before = u.undo.epoch;

        u.switchVault(const LocalVaultRef('/vaults/Other Vault'));
        expect(u.undo.epoch, isNot(before), reason: 'a drop moves the epoch');
        u.undo.record(step, epoch: before);
        expect(u.history.undoSteps, isEmpty);

        u.undo.record(step, epoch: u.undo.epoch);
        expect(u.history.undoSteps, [step], reason: 'a current epoch records');
        u.undo.record(step);
        expect(u.history.undoSteps, [step, step], reason: 'no epoch records');
      },
    );

    test(
      'closing the last tab moves the epoch so a late record is dropped',
      () {
        final u = _wi369Edges();
        final step = _wi369ReadingMoved(u.canvas);
        final before = u.undo.epoch;

        u.tabs.closeAt(0);
        u.undo.record(step, epoch: before);

        expect(u.history.undoSteps, isEmpty);
      },
    );
  });

  group('older hosted servers', () {
    test('canvasReplayRemoves is true only for the undo of an add and the redo of a remove', () {
      const move = CanvasMoveStep(
        noteId: W369.reading,
        from: Offset.zero,
        to: Offset(1, 1),
      );
      const add = CanvasAddStep(noteId: W369.garden, at: Offset.zero);
      const remove = CanvasRemoveStep([
        CanvasPlacement(noteId: W369.reading, x: 0, y: 0),
      ]);
      expect(canvasReplayRemoves(move, redo: false), isFalse);
      expect(canvasReplayRemoves(move, redo: true), isFalse);
      expect(canvasReplayRemoves(add, redo: false), isTrue);
      expect(canvasReplayRemoves(add, redo: true), isFalse);
      expect(canvasReplayRemoves(remove, redo: false), isFalse);
      expect(canvasReplayRemoves(remove, redo: true), isTrue);
    });

    test('the undo of an add sends nothing and keeps the step without canvas_edits', () async {
      final u = _wi369Edges(supported: false);
      u.canvas.place(W369.board, W369.garden, const Offset(300, 300));
      const step = CanvasAddStep(noteId: W369.garden, at: Offset(300, 300));
      u.undo.record(step);

      expect(await u.undo.undo(), CanvasUndoOutcome.unsupported);
      expect(u.canvas.writeCount, 0);
      expect(u.revision, 0, reason: 'nothing was sent: nothing to refetch');
      expect(u.history.undoSteps, [step], reason: 'still undoable');
      expect(u.history.redoSteps, isEmpty);

      // A later probe finds canvas_edits: the same step now replays.
      u.supported = true;
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.removes, hasLength(1));
      expect(u.history.undoSteps, isEmpty);
      expect(u.history.redoSteps, [step]);
    });

    test('the redo of a remove sends nothing and keeps the step without canvas_edits', () async {
      final u = _wi369Edges();
      u.canvas.unplace(W369.board, W369.reading);
      final step = CanvasRemoveStep([
        CanvasPlacement(
          noteId: W369.reading,
          x: W369.readingAt.dx,
          y: W369.readingAt.dy,
        ),
      ]);
      u.undo.record(step);
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);
      expect(u.canvas.adds, hasLength(1));

      u.supported = false;
      expect(await u.undo.redo(), CanvasUndoOutcome.unsupported);
      expect(u.canvas.removes, isEmpty);
      expect(u.canvas.writeCount, 1, reason: 'only the undo wrote');
      expect(u.history.redoSteps, [step], reason: 'still redoable');
      expect(u.history.undoSteps, isEmpty);

      u.supported = true;
      expect(await u.undo.redo(), CanvasUndoOutcome.applied);
      expect(u.canvas.removes, hasLength(1));
    });

    test('moves, the undo of a remove and the redo of an add replay without canvas_edits', () async {
      final u = _wi369Edges();
      u.canvas.place(W369.board, W369.garden, const Offset(300, 300));
      const add = CanvasAddStep(noteId: W369.garden, at: Offset(300, 300));
      u.undo.record(add);
      expect(await u.undo.undo(), CanvasUndoOutcome.applied);

      u.supported = false;
      expect(await u.undo.redo(), CanvasUndoOutcome.applied, reason: 'add');
      expect(u.canvas.adds, hasLength(1));

      final move = _wi369ReadingMoved(u.canvas);
      u.undo.record(move);
      expect(await u.undo.undo(), CanvasUndoOutcome.applied, reason: 'move');
      expect(u.canvas.moves, hasLength(1));
      expect(await u.undo.redo(), CanvasUndoOutcome.applied, reason: 'move');
      expect(u.canvas.moves, hasLength(2));

      u.canvas.unplace(W369.board, W369.q1);
      u.undo.record(
        CanvasRemoveStep([
          CanvasPlacement(noteId: W369.q1, x: W369.q1At.dx, y: W369.q1At.dy),
        ]),
      );
      expect(await u.undo.undo(), CanvasUndoOutcome.applied, reason: 'remove');
      expect(u.canvas.placedAt(W369.board, W369.q1), W369.q1At);
    });
  });
}
