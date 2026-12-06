// Mind map screen-reader labels (Spec #349 R89; rulings D14, D14b; WI #359).
// Shared by the desktop Map view and the phone map (C2), so it lives with the
// model and imports no widgets.

import 'mind_map_document.dart';
import 'mind_map_layout.dart';

/// What a screen reader reads for [card] (R89): `<text>, level <N>`, the
/// task state and `folded, <N> hidden`; the central node
/// `<title>, central idea`.
String mindMapNodeLabel(MindMapNodeLayout card) {
  final node = card.node;
  final text = mindMapDisplayText(node, card.role);
  if (card.role == MindMapRole.central) return '$text, central idea';
  final parts = [text, 'level ${node.indexPath.length}'];
  switch (node.task) {
    case MindMapTask.done:
      parts.add('task, done');
    case MindMapTask.open:
      parts.add('task, not done');
    case MindMapTask.none:
      break;
  }
  if (card.hiddenCount > 0) parts.add('folded, ${card.hiddenCount} hidden');
  return parts.join(', ');
}
