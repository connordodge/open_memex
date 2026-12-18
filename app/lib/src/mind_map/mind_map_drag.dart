// Mind map drag session (Spec #349 R65, R70-R73, R35/R36; rulings D2, D3,
// D16; WI #375): the pure part of dragging one branch, shared by the desktop
// and phone drag layers so the outcomes and the pill words are the same on
// both platforms (R71). It asks #357's `dropOutcomeAt` for the outcome at a
// map point and maps the outcome to #356's move command. No Flutter import
// beyond the dart:ui geometry `dropOutcomeAt` needs.

import 'dart:ui' show Offset;

import 'mind_map_drop.dart';
import 'mind_map_edits.dart';
import 'mind_map_layout.dart';
import 'mind_map_view_state.dart';

/// A drag of the branch at index path [dragged].
class MindMapDragSession {
  /// Starts a drag of the node at index path [path]; null for the central
  /// node (`[]`), which can't be dragged.
  static MindMapDragSession? start(List<int> path) => null;

  /// The dragged node's index path.
  List<int> get dragged => const [];

  /// The outcome at the last [hover]; [DropCancel] before any.
  DropOutcome get outcome => const DropCancel();

  /// Hovers map point [point] over [layout] (shown under [viewState]) and
  /// returns the outcome there (#357's `dropOutcomeAt`).
  DropOutcome hover(
    MindMapLayout layout,
    Offset point,
    MindMapViewState viewState,
  ) => const DropCancel();

  /// The pill's words for [outcome] (R71).
  String get pillText => '';

  /// The #356 command releasing at [outcome] runs, or null when the release
  /// changes nothing (refused, cancel).
  MindMapCommand? commit() => null;
}
