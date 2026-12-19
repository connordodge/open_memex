// Find in map's state (Spec #349 R40-R42, TD13; rulings D12, D16; WI #376):
// one per map note, shared by the desktop Map view and the phone map. In
// memory only; never saved and never an undo step (D11).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mind_map/mind_map_document.dart';
import '../mind_map/mind_map_find.dart';
import '../mind_map/mind_map_paint.dart';
import '../mind_map/mind_map_view_state.dart';
import 'mind_map_controller.dart';

/// One map's Find state.
class MindMapFindState {
  const MindMapFindState({
    this.open = false,
    this.query = '',
    this.matches = const [],
    this.index,
    this.focusRequest = 0,
    this.moves = 0,
    this.doc,
  });

  /// Whether the Find bar shows.
  final bool open;

  /// The query in the field (kept when the bar closes).
  final String query;

  /// The index paths of the matching nodes (`[]` is the central node), in
  /// `findMatches` order.
  final List<List<int>> matches;

  /// The current match's index into [matches]; null when there is none.
  final int? index;

  /// Raised by every request to focus the field (open, ⌘F on an open bar).
  final int focusRequest;

  /// Raised every time the person moves to a match (typing, a step, an
  /// open): the hosts centre the current match on each (R40). A change of
  /// the map that keeps the current match raises nothing.
  final int moves;

  /// The document [matches] were found in; null when unknown (then they
  /// are taken to be the given document's). See [mindMapFindSynced].
  final MindMapDocument? doc;

  /// The current match's index path, or null.
  List<int>? get current {
    final i = index;
    return i == null || i >= matches.length ? null : matches[i];
  }

  MindMapFindState _copy({
    bool? open,
    String? query,
    List<List<int>>? matches,
    int? Function()? index,
    int? focusRequest,
    int? moves,
    MindMapDocument? doc,
  }) => MindMapFindState(
    open: open ?? this.open,
    query: query ?? this.query,
    matches: matches ?? this.matches,
    index: index == null ? this.index : index(),
    focusRequest: focusRequest ?? this.focusRequest,
    moves: moves ?? this.moves,
    doc: doc ?? this.doc,
  );
}

/// Opens, steps and closes one map's Find (keyed by note id). Alive while a
/// map host shows the map: a host that goes (Text view, another tab) takes
/// the bar with it, so the map shows it closed when it comes back.
class MindMapFindNotifier
    extends AutoDisposeFamilyNotifier<MindMapFindState, String> {
  @override
  MindMapFindState build(String noteId) {
    // The matches follow the map while the bar is open (AC 11).
    ref.listen<MindMapDocument>(
      mindMapControllerProvider(noteId).select((s) => s.doc),
      (_, doc) {
        state = mindMapFindSynced(state, doc);
      },
    );
    return const MindMapFindState();
  }

  MindMapDocument get _doc => ref.read(mindMapControllerProvider(arg)).doc;

  /// Opens the bar on the last query and focuses its field; on an open bar
  /// it focuses the field again.
  void open() {
    if (state.open) {
      state = state._copy(focusRequest: state.focusRequest + 1);
      return;
    }
    final opened = _rematched(
      state._copy(open: true, focusRequest: state.focusRequest + 1),
      _doc,
      keep: true,
    );
    state = opened.current == null
        ? opened
        : opened._copy(moves: opened.moves + 1);
  }

  /// Sets the query; the matches follow it and the first is current.
  void setQuery(String query) {
    if (query == state.query && state.open) return;
    final next = _rematched(state._copy(query: query), _doc, keep: false);
    state = next.current == null ? next : next._copy(moves: next.moves + 1);
  }

  /// Steps to the next match, wrapping from the last to the first. A closed
  /// bar opens on the last query first (⌘G).
  void next() => _step(1);

  /// Steps to the previous match, wrapping from the first to the last.
  void previous() => _step(-1);

  void _step(int by) {
    if (!state.open) open();
    final n = state.matches.length;
    final i = state.index;
    if (n == 0 || i == null) return;
    final int to;
    if (by > 0) {
      to = i + 1 < n ? i + 1 : 0;
    } else {
      to = i > 0 ? i - 1 : n - 1;
    }
    state = state._copy(index: () => to, moves: state.moves + 1);
  }

  /// Closes the bar; a fold opened for find folds again (the hosts lay out
  /// the controller's view state once no match is current).
  void close() {
    if (!state.open) return;
    state = state._copy(open: false, matches: const [], index: () => null);
  }
}

/// Find in map, keyed by map note id.
final mindMapFindStateProvider = NotifierProvider.autoDispose
    .family<MindMapFindNotifier, MindMapFindState, String>(
      MindMapFindNotifier.new,
    );

/// [find] with its matches found again in [doc] when they were found in
/// another document (an edit, here or elsewhere, while the bar is open; AC
/// 11): the current match stays on the same node while it still matches,
/// found by its node-text path and its place among the matches with that
/// path, so an earlier sibling added, deleted or moved never moves it to
/// another node. A node whose own text or an ancestor's changed is found
/// by its index path, else the current index (clamped) stays. [find] itself
/// while the bar is closed or its matches are already [doc]'s. Raises no
/// move (nothing is centred). The hosts read Find through this, so a
/// relayout that runs before Find's own listener never shows a stale match.
MindMapFindState mindMapFindSynced(MindMapFindState find, MindMapDocument doc) {
  final had = find.doc;
  if (!find.open || had == null || identical(had, doc)) return find;
  return _rematched(find, doc, keep: true);
}

/// [s] with its matches found in [doc]: [keep] stays on the current
/// match's node (see [mindMapFindSynced]); otherwise the first match.
MindMapFindState _rematched(
  MindMapFindState s,
  MindMapDocument doc, {
  required bool keep,
}) {
  final matches = findMatches(doc, s.query);
  int? index;
  if (matches.isNotEmpty) {
    index = 0;
    final before = s.current;
    if (keep && before != null) {
      index =
          _sameNode(s, before, doc, matches) ??
          _indexOf(matches, before) ??
          (s.index ?? 0).clamp(0, matches.length - 1);
    }
  }
  return s._copy(matches: matches, index: () => index, doc: doc);
}

/// The index into [matches] (found in [doc]) of the node [s]'s current
/// match [before] named in the document [s] was found in: the same
/// node-text path, the same place among the matches with that path (else
/// the last of them). Null when [s] has no document or no match has that
/// path.
int? _sameNode(
  MindMapFindState s,
  List<int> before,
  MindMapDocument doc,
  List<List<int>> matches,
) {
  final had = s.doc;
  if (had == null) return null;
  final node = findNodeAt(had, before);
  if (node == null) return null;
  final text = node.textPath;
  var place = 0;
  final current = s.index ?? 0;
  for (var i = 0; i < current && i < s.matches.length; i++) {
    final other = findNodeAt(had, s.matches[i]);
    if (other != null && _sameText(other.textPath, text)) place++;
  }
  int? last;
  var seen = 0;
  for (var i = 0; i < matches.length; i++) {
    final other = findNodeAt(doc, matches[i]);
    if (other == null || !_sameText(other.textPath, text)) continue;
    if (seen == place) return i;
    seen++;
    last = i;
  }
  return last;
}

int? _indexOf(List<List<int>> matches, List<int> path) {
  final i = matches.indexWhere((m) => _samePath(m, path));
  return i < 0 ? null : i;
}

bool _sameText(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _samePath(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _keyOf(List<int> path) => path.isEmpty ? 'c' : path.join('.');

/// The current match's node in [doc] while the bar is open, or null.
MindMapNode? mindMapFindCurrentNode(
  MindMapFindState find,
  MindMapDocument doc,
) {
  final synced = mindMapFindSynced(find, doc);
  final path = synced.current;
  if (!synced.open || path == null) return null;
  return findNodeAt(doc, path);
}

/// The name the folded-match hint gives [node]: its text as the card shows
/// it, in the case it was typed (pack 376).
String mindMapFindName(MindMapNode node) => findShownText(node);

/// The view state a map host lays out while Find is open: [viewState] with
/// the current match's folded ancestors unfolded (R41). For layout and paint
/// only; never handed to the controller or saved (D11).
MindMapViewState mindMapFindViewState(
  MindMapFindState find,
  MindMapDocument doc,
  MindMapViewState viewState,
) {
  final node = mindMapFindCurrentNode(find, doc);
  return node == null ? viewState : revealFor(viewState, node.textPath);
}

/// The outermost fold Find opened to show the current match, or null: the
/// node the folded-match hint names (D3 cell 13).
MindMapNode? mindMapFindOpenedFold(
  MindMapFindState find,
  MindMapDocument doc,
  MindMapViewState viewState,
) {
  final node = mindMapFindCurrentNode(find, doc);
  if (node == null) return null;
  for (final path in foldedAncestors(
    viewState.forDocument(doc),
    node.textPath,
  )) {
    final folded =
        doc.nodeAtTextPath(path) ?? (path.isEmpty ? doc.central : null);
    if (folded != null) return folded;
  }
  return null;
}

/// [base] with Find's looks (R42): the current match as current, every
/// other match as a match. The current match's whole text goes on the chip,
/// as board D3-12 draws `Belém bakery` for `belém` (no `matchRanges`).
/// [base] itself while the bar is closed or nothing matches; the selection
/// input is never touched.
MindMapDecorations mindMapFindDecorations(
  MindMapDecorations base,
  MindMapFindState given,
  MindMapDocument doc,
) {
  final find = mindMapFindSynced(given, doc);
  if (!find.open || find.matches.isEmpty) return base;
  final current = find.current;
  final currentKey = current == null ? null : _keyOf(current);
  return MindMapDecorations(
    selected: base.selected,
    alsoSelected: base.alsoSelected,
    editing: base.editing,
    dimmed: base.dimmed,
    glow: base.glow,
    findMatches: {
      for (final m in find.matches)
        if (_keyOf(m) != currentKey) _keyOf(m),
    },
    currentMatch: currentKey,
  );
}

/// [d] without its live-change glow: what a map painter draws under the
/// fading glow layer. The selection, the edit, a drag's dim and Find's
/// looks stay, so a glow fading out never fades Find's outlines with it.
MindMapDecorations mindMapWithoutGlow(MindMapDecorations d) =>
    MindMapDecorations(
      selected: d.selected,
      alsoSelected: d.alsoSelected,
      editing: d.editing,
      findMatches: d.findMatches,
      currentMatch: d.currentMatch,
      matchRanges: d.matchRanges,
      dimmed: d.dimmed,
    );

/// Whether [a] and [b] draw Find the same: a painter repaints otherwise.
bool mindMapSameFindLooks(MindMapDecorations a, MindMapDecorations b) {
  if (a.currentMatch != b.currentMatch) return false;
  if (a.findMatches.length != b.findMatches.length ||
      !a.findMatches.containsAll(b.findMatches)) {
    return false;
  }
  return true;
}

/// Whether two view states fold the same nodes (a host lays out again
/// otherwise).
bool mindMapSameFolds(MindMapViewState? a, MindMapViewState? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.collapsed.length != b.collapsed.length) return false;
  for (var i = 0; i < a.collapsed.length; i++) {
    final x = a.collapsed[i];
    final y = b.collapsed[i];
    if (x.length != y.length) return false;
    for (var j = 0; j < x.length; j++) {
      if (x[j] != y[j]) return false;
    }
  }
  return true;
}
