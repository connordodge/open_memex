// Mind map drop geometry (Spec #349 R36, R71; rulings D3, D16; WI #357):
// where a dragged branch would land. One implementation for desktop and
// phone; C5 (#375) runs the outcomes through A2's MoveInto / MoveTo /
// SetSide. Pure: no package:flutter, only dart:ui geometry and the model.
//
// Bands (pack 357): top 30% of a card is "between, above it", bottom 30%
// "between, below it", middle 40% "into". The gap between sibling cards is
// "between" too.

import 'dart:math' show max, min;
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
  String get label => 'Move into ${mindMapText(target)}';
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
  String get label {
    final a = above;
    final b = below;
    if (a == null) return b == null ? '' : 'Above ${mindMapText(b)}';
    if (b == null) return 'Below ${mindMapText(a)}';
    return 'Between ${mindMapText(a)} and ${mindMapText(b)}';
  }
}

/// A main branch dragged across the centre in Balanced (never in Right).
final class DropToSide extends DropOutcome {
  const DropToSide(this.side);

  final MindMapSide side;

  /// `To left side` / `To right side`.
  @override
  String get label => 'To ${side.name} side';
}

/// A target inside the dragged branch.
final class DropRefused extends DropOutcome {
  const DropRefused(this.target);

  final MindMapNode target;

  /// `Can’t drop into its own branch` (U+2019, as the board writes it).
  @override
  String get label => 'Can\u2019t drop into its own branch';
}

/// Off any target.
final class DropCancel extends DropOutcome {
  const DropCancel();

  /// `Release to cancel`.
  @override
  String get label => 'Release to cancel';
}

/// The share of a card's height, at its top and at its bottom, that drops
/// between siblings; the middle 40% drops into the card (pack 357).
const mindMapDropBand = 0.3;

/// The slot bar's thickness in [DropBetween.slotRect].
const mindMapSlotBarHeight = 2.0;

/// The outcome of releasing the branch at index path [dragged] at [point]
/// (map coordinates) over [layout].
///
/// Over a card: [DropRefused] inside the dragged branch, else its bands
/// (top 30% the slot above it, bottom 30% the slot below it, middle 40%
/// [DropInto]; the central card is all "into", and an only child's bands
/// read `Above A` and `Below A`). Between
/// two sibling cards: that slot. On empty space past the central card's
/// centre, a main branch from the other side gives [DropToSide] in
/// Balanced. Anywhere else: [DropCancel].
DropOutcome dropOutcomeAt(
  MindMapLayout layout,
  Offset point,
  List<int> dragged,
  MindMapViewState viewState,
) {
  final drop = _Drop(layout, dragged);
  for (final card in layout.nodes.values) {
    if (!card.rect.contains(point)) continue;
    if (drop.inBranch(card.key)) return DropRefused(card.node);
    return drop.overCard(card, point);
  }
  // A gap can sit inside both a parent's stack and a deeper stack (a narrow
  // branch's children beside a wide later sibling): the deepest parent wins,
  // so the slot is the one nearest the pointer.
  List<MindMapNodeLayout>? best;
  var bestAt = 0;
  var bestDepth = -1;
  for (final stack in drop.stacks.values) {
    if (stack.length < 2) continue;
    var left = stack.first.rect.left;
    var right = stack.first.rect.right;
    for (final card in stack) {
      left = min(left, card.rect.left);
      right = max(right, card.rect.right);
    }
    if (point.dx < left || point.dx > right) continue;
    final depth = stack.first.node.indexPath.length;
    if (depth <= bestDepth) continue;
    for (var i = 1; i < stack.length; i++) {
      if (point.dy < stack[i - 1].rect.bottom || point.dy > stack[i].rect.top) {
        continue;
      }
      best = stack;
      bestAt = i;
      bestDepth = depth;
      break;
    }
  }
  if (best != null) {
    final parentKey = mindMapParentKey(best[bestAt].node)!;
    if (drop.inBranch(parentKey)) {
      return DropRefused(layout.nodes[parentKey]!.node);
    }
    return drop.slot(best, bestAt);
  }
  final central = layout.nodes['c'];
  final card = layout.nodes[drop.key];
  if (dragged.length == 1 &&
      viewState.layout == MindMapLayoutStyle.balanced &&
      layout.style == MindMapLayoutStyle.balanced &&
      central != null &&
      card != null) {
    final centre = central.rect.center.dx;
    if (card.side == MindMapSide.right && point.dx < centre) {
      return const DropToSide(MindMapSide.left);
    }
    if (card.side == MindMapSide.left && point.dx > centre) {
      return const DropToSide(MindMapSide.right);
    }
  }
  return const DropCancel();
}

class _Drop {
  _Drop(this.layout, List<int> dragged)
    : key = dragged.isEmpty ? 'c' : dragged.join('.') {
    for (final card in layout.nodes.values) {
      final parent = mindMapParentKey(card.node);
      if (parent == null) continue;
      (stacks['$parent ${card.side.name}'] ??= []).add(card);
    }
  }

  final MindMapLayout layout;

  /// The dragged branch's index key.
  final String key;

  /// The visible children of each parent, per side, top to bottom.
  final stacks = <String, List<MindMapNodeLayout>>{};

  bool inBranch(String other) =>
      key == 'c' || other == key || other.startsWith('$key.');

  List<MindMapNodeLayout> stackOf(MindMapNodeLayout card) =>
      stacks['${mindMapParentKey(card.node)} ${card.side.name}']!;

  DropOutcome overCard(MindMapNodeLayout card, Offset point) {
    final parentKey = mindMapParentKey(card.node);
    if (parentKey == null) return DropInto(card.node);
    final f = (point.dy - card.rect.top) / card.rect.height;
    final stack = stackOf(card);
    final at = stack.indexOf(card);
    if (f < mindMapDropBand) return slot(stack, at);
    if (f > 1 - mindMapDropBand) return slot(stack, at + 1);
    return DropInto(card.node);
  }

  /// The slot before [stack]`[at]` (after the last card when [at] is its
  /// length).
  DropBetween slot(List<MindMapNodeLayout> stack, int at) {
    final above = at > 0 ? stack[at - 1] : null;
    final below = at < stack.length ? stack[at] : null;
    final any = (below ?? above)!;
    final parent = layout.nodes[mindMapParentKey(any.node)!]!;
    final gap = parent.role == MindMapRole.central
        ? layout.metrics.mainBranchGap
        : layout.metrics.siblingGap;
    final double y;
    if (above != null && below != null) {
      y = (above.rect.bottom + below.rect.top) / 2;
    } else if (above != null) {
      y = above.rect.bottom + gap / 2;
    } else {
      y = below!.rect.top - gap / 2;
    }
    var left = any.rect.left;
    var right = any.rect.right;
    for (final card in [?above, ?below]) {
      left = min(left, card.rect.left);
      right = max(right, card.rect.right);
    }
    return DropBetween(
      parent: parent.node,
      index: below != null
          ? below.node.indexPath.last
          : above!.node.indexPath.last + 1,
      above: above?.node,
      below: below?.node,
      slotRect: Rect.fromLTRB(
        left,
        y - mindMapSlotBarHeight / 2,
        right,
        y + mindMapSlotBarHeight / 2,
      ),
      side:
          parent.role == MindMapRole.central &&
              layout.style == MindMapLayoutStyle.balanced
          ? any.side
          : null,
    );
  }
}
