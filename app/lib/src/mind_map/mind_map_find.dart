// Find in map, the pure part (Spec #349 R40, R41; rulings D11, D16; WI
// #376): which nodes match a query, and the view state that shows a folded
// match for as long as it is current. No Flutter imports.

import 'mind_map_document.dart';
import 'mind_map_view_state.dart';

/// The text a card shows for [node]: wikilinks by their alias or title (R6),
/// as `mindMapText` in the layout reads it (that file uses dart:ui).
String findShownText(MindMapNode node) => node.displayRuns.isEmpty
    ? node.text
    : node.displayRuns.map((r) => r.text).join();

/// The index paths (`[]` is the central node) of the nodes of [document]
/// whose displayed text (wikilinks by their alias or title, as R6 shows
/// them) contains [query] as a case-insensitive substring, nodes in folded
/// branches included: the central node first, then body order (a pre-order
/// walk). An empty [query] has no matches.
List<List<int>> findMatches(MindMapDocument document, String query) {
  if (query.isEmpty) return const [];
  final needle = query.toLowerCase();
  final matches = <List<int>>[];
  void visit(MindMapNode node) {
    if (findShownText(node).toLowerCase().contains(needle)) {
      matches.add(node.indexPath);
    }
    for (final child in node.children) {
      visit(child);
    }
  }

  visit(document.central);
  return matches;
}

/// The node of [document] at index path [path], or null.
MindMapNode? findNodeAt(MindMapDocument document, List<int> path) {
  var node = document.central;
  for (final i in path) {
    if (i < 0 || i >= node.children.length) return null;
    node = node.children[i];
  }
  return node;
}

/// Whether [ancestor] is a strict prefix of [path].
bool _isAncestor(List<String> ancestor, List<String> path) {
  if (ancestor.length >= path.length) return false;
  for (var i = 0; i < ancestor.length; i++) {
    if (ancestor[i] != path[i]) return false;
  }
  return true;
}

/// The folded ancestors of the node at node-text path [textPath] in
/// [viewState], outermost first.
List<List<String>> foldedAncestors(
  MindMapViewState viewState,
  List<String> textPath,
) => [
  for (final path in viewState.collapsed)
    if (_isAncestor(path, textPath)) path,
]..sort((a, b) => a.length.compareTo(b.length));

/// [viewState] with the folded ancestors of the node at node-text path
/// [textPath] removed from `collapsed`, so that node is laid out. For layout
/// and paint only: it never reaches the controller or the save path (D11).
/// The node's own fold and every other fold stay; with nothing to unfold it
/// returns [viewState] itself.
MindMapViewState revealFor(MindMapViewState viewState, List<String> textPath) {
  if (!viewState.collapsed.any((p) => _isAncestor(p, textPath))) {
    return viewState;
  }
  return MindMapViewState(
    layout: viewState.layout,
    collapsed: [
      for (final path in viewState.collapsed)
        if (!_isAncestor(path, textPath)) path,
    ],
    sides: viewState.sides,
  );
}
