import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';
import '../vault_access/canvas_access.dart';
import 'canvas_edit_support.dart';
import 'tabs_state.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The snackbar shown when an undo or redo can no longer apply: its replay
/// failed with `not_found` (the note or the canvas is gone).
const kCanvasUndoGone = "Can't undo: the note or canvas is gone.";

/// One note's placement on a canvas: where a remove step puts it back.
@immutable
class CanvasPlacement {
  const CanvasPlacement({
    required this.noteId,
    required this.x,
    required this.y,
  });

  final String noteId;
  final double x;
  final double y;
}

/// One canvas undo step (TD10): a move, an add or a remove.
@immutable
sealed class CanvasUndoStep {
  const CanvasUndoStep();
}

/// One drag of one node, from [from] to [to] (canvas coordinates).
final class CanvasMoveStep extends CanvasUndoStep {
  const CanvasMoveStep({
    required this.noteId,
    required this.from,
    required this.to,
  });

  final String noteId;
  final Offset from;
  final Offset to;
}

/// A note dropped onto the canvas at [at].
final class CanvasAddStep extends CanvasUndoStep {
  const CanvasAddStep({required this.noteId, required this.at});

  final String noteId;
  final Offset at;
}

/// One ⌫ or `Remove from canvas` action: every removed note with its x, y.
final class CanvasRemoveStep extends CanvasUndoStep {
  const CanvasRemoveStep(this.placements);

  final List<CanvasPlacement> placements;
}

/// What an undo or redo did.
enum CanvasUndoOutcome {
  /// The stack was empty: nothing was sent.
  nothing,

  /// The step replayed.
  applied,

  /// The replay failed with `not_found`; the step was dropped.
  gone,

  /// The replay would remove a placement on a hosted server without the
  /// canvas routes (R86, D23): nothing was sent and the step stays put.
  unsupported,
}

/// Whether replaying [step] ([redo]) or its inverse removes a placement: the
/// undo of an add or the redo of a remove. Those need the canvas routes
/// (`canvasEditsSupportedProvider`, R86, D23).
bool canvasReplayRemoves(CanvasUndoStep step, {required bool redo}) =>
    switch (step) {
      CanvasMoveStep() => false,
      CanvasAddStep() => !redo,
      CanvasRemoveStep() => redo,
    };

/// One canvas's undo and redo stacks, oldest first.
@immutable
class CanvasUndoHistory {
  const CanvasUndoHistory({
    this.undoSteps = const <CanvasUndoStep>[],
    this.redoSteps = const <CanvasUndoStep>[],
  });

  final List<CanvasUndoStep> undoSteps;
  final List<CanvasUndoStep> redoSteps;
}

/// The per-canvas command stack (TD10, D11). In memory; kept while a tab
/// shows the canvas and dropped when its last tab closes or another vault
/// opens (canvas ids can repeat across vaults). Undo replays the
/// inverse of the newest step through the canvas ops (`moveNode`,
/// `removeFromCanvas`, `addToCanvas`), redo replays the step; a new step
/// clears the redo stack.
///
/// A replay that fails with `not_found` (the note or the canvas is gone)
/// drops the step: it is on neither stack afterwards and the outcome is
/// [CanvasUndoOutcome.gone]. Any other failure puts the step back where it
/// was and rethrows. Every replay that sends a write bumps
/// `vaultRevisionProvider` once so the canvas refetches. A replay that would
/// remove a placement where `canvasEditsSupportedProvider` is false sends
/// nothing and reports [CanvasUndoOutcome.unsupported].
///
/// Once the history is dropped, writes that were still running when it was
/// change nothing in it: a replay ending then puts no step back, and a
/// [record] given the [epoch] read before its write records nothing.
class CanvasUndoNotifier extends FamilyNotifier<CanvasUndoHistory, String> {
  @override
  CanvasUndoHistory build(String canvasId) {
    // The history lives as long as some tab shows the canvas (zoomed or not,
    // active or not); the moment none does, it is dropped.
    ref.listen<TabsState>(tabsProvider, (_, tabs) {
      if (!_shownIn(tabs, canvasId)) _drop();
    });
    // Another vault may hold a canvas with the same id: its steps are not
    // this vault's.
    ref.listen<VaultRef?>(currentVaultProvider, (previous, next) {
      if (previous != next) _drop();
    });
    return const CanvasUndoHistory();
  }

  int _epoch = 0;

  /// Changes each time the history is dropped. Read it before a write whose
  /// step is recorded after the write, and pass it to [record].
  int get epoch => _epoch;

  void _drop() {
    _epoch++;
    state = const CanvasUndoHistory();
  }

  static bool _shownIn(TabsState tabs, String canvasId) =>
      tabs.tabs.any((t) => t is CanvasTab && t.id == canvasId);

  /// Pushes [step] and clears the redo stack. With [epoch] (read before the
  /// step's write), records nothing if the history was dropped since.
  void record(CanvasUndoStep step, {int? epoch}) {
    if (epoch != null && epoch != _epoch) return;
    state = CanvasUndoHistory(undoSteps: [...state.undoSteps, step]);
  }

  /// Replays the inverse of the newest step.
  Future<CanvasUndoOutcome> undo() => _replay(redo: false);

  /// Replays the newest undone step.
  Future<CanvasUndoOutcome> redo() => _replay(redo: true);

  Future<CanvasUndoOutcome> _replay({required bool redo}) async {
    final from = redo ? state.redoSteps : state.undoSteps;
    if (from.isEmpty) return CanvasUndoOutcome.nothing;
    final access = ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return CanvasUndoOutcome.nothing;
    final step = from.last;
    if (canvasReplayRemoves(step, redo: redo) &&
        !ref.read(canvasEditsSupportedProvider)) {
      return CanvasUndoOutcome.unsupported;
    }
    final revision = ref.read(vaultRevisionProvider.notifier);
    final epoch = _epoch;
    // Off its stack before the first write, so a second ⌘Z while this one
    // runs replays the step before it.
    state = redo
        ? CanvasUndoHistory(
            undoSteps: state.undoSteps,
            redoSteps: from.sublist(0, from.length - 1),
          )
        : CanvasUndoHistory(
            undoSteps: from.sublist(0, from.length - 1),
            redoSteps: state.redoSteps,
          );
    var gone = false;
    try {
      for (final write in _writes(access.canvas, step, redo: redo)) {
        try {
          await write();
        } on MemexException catch (e) {
          if (e.code != 'not_found') rethrow;
          gone = true;
        }
      }
    } catch (_) {
      // Earlier writes of the step may have landed: refetch.
      revision.state++;
      // Not a stale step: put it back so the user can try again (unless the
      // history was dropped meanwhile).
      if (epoch == _epoch) {
        state = redo
            ? CanvasUndoHistory(
                undoSteps: state.undoSteps,
                redoSteps: [...state.redoSteps, step],
              )
            : CanvasUndoHistory(
                undoSteps: [...state.undoSteps, step],
                redoSteps: state.redoSteps,
              );
      }
      rethrow;
    }
    revision.state++;
    if (gone) return CanvasUndoOutcome.gone;
    if (epoch != _epoch) return CanvasUndoOutcome.applied;
    state = redo
        ? CanvasUndoHistory(
            undoSteps: [...state.undoSteps, step],
            redoSteps: state.redoSteps,
          )
        : CanvasUndoHistory(
            undoSteps: state.undoSteps,
            redoSteps: [...state.redoSteps, step],
          );
    return CanvasUndoOutcome.applied;
  }

  /// The canvas writes that replay [step] ([redo]) or its inverse.
  List<Future<void> Function()> _writes(
    CanvasAccess canvas,
    CanvasUndoStep step, {
    required bool redo,
  }) {
    final canvasId = arg;
    Future<void> move(String noteId, Offset at) =>
        canvas.moveNode(canvasId: canvasId, noteId: noteId, x: at.dx, y: at.dy);
    Future<void> add(String noteId, double x, double y) =>
        canvas.addToCanvas(canvasId: canvasId, noteId: noteId, x: x, y: y);
    Future<void> remove(String noteId) =>
        canvas.removeFromCanvas(canvasId: canvasId, noteId: noteId);
    return switch (step) {
      CanvasMoveStep(:final noteId, :final from, :final to) => [
        () => move(noteId, redo ? to : from),
      ],
      CanvasAddStep(:final noteId, :final at) => [
        redo ? () => add(noteId, at.dx, at.dy) : () => remove(noteId),
      ],
      CanvasRemoveStep(:final placements) => [
        for (final p in placements)
          redo ? () => remove(p.noteId) : () => add(p.noteId, p.x, p.y),
      ],
    };
  }
}

/// Family keyed by canvas id.
final canvasUndoProvider =
    NotifierProvider.family<CanvasUndoNotifier, CanvasUndoHistory, String>(
      CanvasUndoNotifier.new,
    );
