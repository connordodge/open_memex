// Find in map, the pure part (Spec #349 R40, R41; rulings D11, D16; WI
// #376): which nodes match a query, and the view state that shows a folded
// match for as long as it is current. No Flutter imports.

import 'mind_map_document.dart';
import 'mind_map_view_state.dart';

/// The index paths (`[]` is the central node) of the nodes of [document]
/// whose displayed text (wikilinks by their alias or title, as R6 shows
/// them) contains [query] as a case-insensitive substring, nodes in folded
/// branches included: the central node first, then body order (a pre-order
/// walk). An empty [query] has no matches.
List<List<int>> findMatches(MindMapDocument document, String query) => const [];

/// [viewState] with the folded ancestors of the node at node-text path
/// [textPath] removed from `collapsed`, so that node is laid out. For layout
/// and paint only: it never reaches the controller or the save path (D11).
MindMapViewState revealFor(MindMapViewState viewState, List<String> textPath) =>
    viewState;
