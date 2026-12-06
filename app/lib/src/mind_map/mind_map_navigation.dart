// Arrow navigation on a laid-out mind map (Spec #349 R29, ruling D13; WI
// #360): a pure function over A3's MindMapLayout. Only visible nodes are
// ever chosen (folded-away ones are not laid out).

import 'mind_map_layout.dart';
import 'mind_map_view_state.dart';

/// An arrow key's direction.
enum MindMapDirection { up, down, left, right }

/// The node an arrow in [direction] moves the selection to from the node
/// at index path [path] (`[]` = central), or null when it stays.
///
/// ↑ / ↓: the previous / next sibling on the same side; at the ends, the
/// nearest visible node above / below on the same side. ← / →: toward the
/// central node / into the first visible child, mirrored on the left
/// side. From the central node → goes to the first right main branch and
/// ← to the first left one.
List<int>? neighbour(
  MindMapLayout layout,
  List<int> path,
  MindMapDirection direction,
) {
  final from = layout.nodes[_key(path)];
  if (from == null) return null;
  if (path.isEmpty) {
    return switch (direction) {
      MindMapDirection.right => _firstMain(layout, MindMapSide.right),
      MindMapDirection.left => _firstMain(layout, MindMapSide.left),
      _ => null,
    };
  }
  final side = from.side;
  switch (direction) {
    case MindMapDirection.up:
    case MindMapDirection.down:
      final down = direction == MindMapDirection.down;
      return _sibling(layout, from, down: down) ??
          _nearest(layout, from, down: down);
    case MindMapDirection.left:
    case MindMapDirection.right:
      final outward =
          (direction == MindMapDirection.right) == (side == MindMapSide.right);
      if (!outward) return path.sublist(0, path.length - 1);
      final children = from.node.children;
      if (children.isEmpty) return null;
      final first = children.first.indexPath;
      return layout.nodes.containsKey(_key(first)) ? first : null;
  }
}

String _key(List<int> path) => path.isEmpty ? 'c' : path.join('.');

/// The first main branch (body order) on [side], or null.
List<int>? _firstMain(MindMapLayout layout, MindMapSide side) {
  for (final card in layout.nodes.values) {
    if (card.depth == 1 && card.side == side) return card.node.indexPath;
  }
  return null;
}

/// The previous / next sibling of [from] on its side, or null at that end.
List<int>? _sibling(
  MindMapLayout layout,
  MindMapNodeLayout from, {
  required bool down,
}) {
  final path = from.node.indexPath;
  final parent = path.sublist(0, path.length - 1);
  final step = down ? 1 : -1;
  for (var i = path.last + step; i >= 0; i += step) {
    final card = layout.nodes[_key([...parent, i])];
    if (card == null) return null;
    if (card.side == from.side) return card.node.indexPath;
  }
  return null;
}

/// The visible node nearest below / above [from] on its side, not in its
/// own subtree: the least vertical distance between card centres, then the
/// least horizontal one.
List<int>? _nearest(
  MindMapLayout layout,
  MindMapNodeLayout from, {
  required bool down,
}) {
  final at = from.rect.center;
  final own = from.node.indexPath;
  MindMapNodeLayout? best;
  var bestDy = double.infinity;
  var bestDx = double.infinity;
  for (final card in layout.nodes.values) {
    final path = card.node.indexPath;
    if (path.isEmpty || card.side != from.side || _within(path, own)) {
      continue;
    }
    final c = card.rect.center;
    final dy = down ? c.dy - at.dy : at.dy - c.dy;
    if (dy <= _epsilon) continue;
    final dx = (c.dx - at.dx).abs();
    if (dy < bestDy - _epsilon || (dy <= bestDy + _epsilon && dx < bestDx)) {
      best = card;
      bestDy = dy;
      bestDx = dx;
    }
  }
  return best?.node.indexPath;
}

/// Centres closer than this count as one row.
const _epsilon = 0.5;

/// Whether [path] is [prefix] or under it.
bool _within(List<int> path, List<int> prefix) {
  if (path.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (path[i] != prefix[i]) return false;
  }
  return true;
}
