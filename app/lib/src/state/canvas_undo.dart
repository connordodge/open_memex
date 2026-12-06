import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
}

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
/// shows the canvas and dropped when its last tab closes. Undo replays the
/// inverse of the newest step through the canvas ops (`moveNode`,
/// `removeFromCanvas`, `addToCanvas`), redo replays the step; a new step
/// clears the redo stack.
// WI #369 skeleton: stubs, no behaviour yet.
class CanvasUndoNotifier extends FamilyNotifier<CanvasUndoHistory, String> {
  @override
  CanvasUndoHistory build(String canvasId) => const CanvasUndoHistory();

  /// Pushes [step] and clears the redo stack.
  void record(CanvasUndoStep step) {}

  /// Replays the inverse of the newest step.
  Future<CanvasUndoOutcome> undo() => Future.value(CanvasUndoOutcome.nothing);

  /// Replays the newest undone step.
  Future<CanvasUndoOutcome> redo() => Future.value(CanvasUndoOutcome.nothing);
}

/// Family keyed by canvas id.
final canvasUndoProvider =
    NotifierProvider.family<CanvasUndoNotifier, CanvasUndoHistory, String>(
      CanvasUndoNotifier.new,
    );
