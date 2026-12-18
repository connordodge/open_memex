// Mind map drag session (Spec #349 R65, R70-R73, R35/R36; rulings D2, D2a,
// D3, D16; WI #375): the pure part of dragging one branch, shared by the
// desktop and phone drag layers so the outcomes and the pill words are the
// same on both platforms (R71). It asks #357's `dropOutcomeAt` for the
// outcome at a map point and maps the outcome to #356's move command. No
// Flutter import beyond the dart:ui geometry `dropOutcomeAt` needs.

import 'dart:ui' show Offset;

import 'mind_map_drop.dart';
import 'mind_map_edits.dart';
import 'mind_map_layout.dart';
import 'mind_map_view_state.dart';

/// A drag of the branch at index path [dragged].
class MindMapDragSession {
  MindMapDragSession._(this.dragged);

  /// Starts a drag of the node at index path [path]; null for the central
  /// node (`[]`), which can't be dragged.
  static MindMapDragSession? start(List<int> path) =>
      path.isEmpty ? null : MindMapDragSession._(List.unmodifiable(path));

  /// The dragged node's index path.
  final List<int> dragged;

  DropOutcome _outcome = const DropCancel();

  /// The outcome at the last [hover]; [DropCancel] before any.
  DropOutcome get outcome => _outcome;

  /// Hovers map point [point] over [layout] (shown under [viewState]) and
  /// returns the outcome there (#357's `dropOutcomeAt`).
  DropOutcome hover(
    MindMapLayout layout,
    Offset point,
    MindMapViewState viewState,
  ) => _outcome = dropOutcomeAt(layout, point, dragged, viewState);

  /// The pill's words for [outcome] (R71): A3's label, the same text on
  /// both platforms.
  String get pillText => _outcome.label;

  /// The #356 command releasing at [outcome] runs, or null when the release
  /// changes nothing (refused, cancel). A slot index passes straight
  /// through: A3 and A2 both count it before the moved node is removed
  /// (D2a).
  MindMapCommand? commit() => switch (_outcome) {
    DropInto(:final target) => MoveInto(dragged, target.indexPath),
    DropBetween(:final parent, :final index, :final side) => MoveTo(
      dragged,
      parent.indexPath,
      index,
      side: side,
    ),
    DropToSide(:final side) => SetSide(dragged, side),
    DropRefused() || DropCancel() => null,
  };
}
