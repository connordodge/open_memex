// Mind map drop geometry (Spec #349 R36, R71; rulings D3, D16; WI #357):
// where a dragged branch would land. One implementation for desktop and
// phone; C5 (#375) runs the outcomes through A2's MoveInto / MoveTo /
// SetSide. Pure: no package:flutter, only dart:ui geometry and the model.
//
// Bands (pack 357): top 30% of a card is "between, above it", bottom 30%
// "between, below it", middle 40% "into". The gap between sibling cards is
// "between" too.

import 'dart:ui' show Offset, Rect;

import 'mind_map_document.dart';
import 'mind_map_layout.dart';
import 'mind_map_view_state.dart';

/// What releasing the drag at a point would do.
sealed class DropOutcome {
  const DropOutcome();

  /// The words shown while hovering, the same on both platforms (R71).
  String get label;
}

/// The middle band of [target]'s card: the branch becomes its last child.
final class DropInto extends DropOutcome {
  const DropInto(this.target);

  final MindMapNode target;

  /// `Move into <target>`.
  @override
  String get label => '';
}

/// A sibling slot of [parent] at child [index], between [above] and
/// [below] (either is null at the first or last slot).
final class DropBetween extends DropOutcome {
  const DropBetween({
    required this.parent,
    required this.index,
    this.above,
    this.below,
    this.slotRect = Rect.zero,
    this.side,
  });

  final MindMapNode parent;

  /// The insertion index among [parent]'s children.
  final int index;
  final MindMapNode? above;
  final MindMapNode? below;

  /// Where C5 draws the slot bar, in map coordinates.
  final Rect slotRect;

  /// For a slot among the main branches in Balanced: the slot's side.
  final MindMapSide? side;

  /// `Between A and B`; `Above A` at the first slot; `Below B` at the last.
  @override
  String get label => '';
}

/// A main branch dragged across the centre in Balanced (never in Right).
final class DropToSide extends DropOutcome {
  const DropToSide(this.side);

  final MindMapSide side;

  /// `To left side` / `To right side`.
  @override
  String get label => '';
}

/// A target inside the dragged branch.
final class DropRefused extends DropOutcome {
  const DropRefused(this.target);

  final MindMapNode target;

  /// `Can’t drop into its own branch` (U+2019, as the board writes it).
  @override
  String get label => '';
}

/// Off any target.
final class DropCancel extends DropOutcome {
  const DropCancel();

  /// `Release to cancel`.
  @override
  String get label => '';
}

/// The outcome of releasing the branch at index path [dragged] at [point]
/// (map coordinates) over [layout].
DropOutcome dropOutcomeAt(
  MindMapLayout layout,
  Offset point,
  List<int> dragged,
  MindMapViewState viewState,
) => const DropCancel();
