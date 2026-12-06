// Find in map's state (Spec #349 R40-R42, TD13; rulings D12, D16; WI #376):
// one per map note, shared by the desktop Map view and the phone map. In
// memory only; never saved and never an undo step (D11).

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One map's Find state.
class MindMapFindState {
  const MindMapFindState({
    this.open = false,
    this.query = '',
    this.matches = const [],
    this.index,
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
}

/// Opens, steps and closes one map's Find (keyed by note id).
class MindMapFindNotifier extends FamilyNotifier<MindMapFindState, String> {
  @override
  MindMapFindState build(String noteId) => const MindMapFindState();

  /// Opens the bar and focuses its field.
  void open() {}

  /// Sets the query; the matches follow it.
  void setQuery(String query) {}

  /// Steps to the next match, wrapping from the last to the first.
  void next() {}

  /// Steps to the previous match, wrapping from the first to the last.
  void previous() {}

  /// Closes the bar; a fold opened for find folds again.
  void close() {}
}

/// Find in map, keyed by map note id.
final mindMapFindStateProvider =
    NotifierProvider.family<MindMapFindNotifier, MindMapFindState, String>(
      MindMapFindNotifier.new,
    );
