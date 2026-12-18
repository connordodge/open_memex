// Links from a mind map (Spec #349 R44-R46, D15; WI #362): the back chip's
// state (the map a note was just opened from, in the same tab) and Turn into
// note's create, which the phone's map (C4, #374) calls too.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';
import '../mind_map/mind_map_document.dart';
import '../mind_map/mind_map_edits.dart';
import '../vault_access/notes_access.dart';
import 'mobile/note_actions_state.dart' show mobileServerText;
import 'tabs_state.dart';

/// Note [noteId] was just opened from map [mapId]'s link chip in the same
/// tab (R45): its toolbar shows the back chip `← <map title>`.
@immutable
class MindMapBackLink {
  const MindMapBackLink({
    required this.mapId,
    required this.noteId,
    this.mapTitle = '',
  });

  final String mapId;
  final String noteId;

  /// The map's title when the note was opened, for a map the titles list
  /// does not hold.
  final String mapTitle;
}

/// The back chip's state: null while no chip shows. Set by a same-tab open
/// from a map's link chip; cleared at the next arrival anywhere else.
final mindMapBackLinkProvider =
    NotifierProvider<MindMapBackLinkNotifier, MindMapBackLink?>(
      MindMapBackLinkNotifier.new,
    );

class MindMapBackLinkNotifier extends Notifier<MindMapBackLink?> {
  /// The arrivals count when [state] was set.
  int _arrivals = 0;

  /// Follows the tabs while a chip shows (only then: a toolbar watching
  /// this provider builds no tabs).
  ProviderSubscription<TabsState>? _tabs;

  @override
  MindMapBackLink? build() {
    ref.onDispose(_stop);
    return null;
  }

  /// Note [noteId] was just opened in the same tab from map [mapId]'s link
  /// chip (map title [mapTitle]).
  void openedFromMap({
    required String mapId,
    required String noteId,
    String mapTitle = '',
  }) {
    _arrivals = ref.read(tabsProvider).arrivals;
    _tabs ??= ref.listen<TabsState>(tabsProvider, _onTabs);
    state = MindMapBackLink(mapId: mapId, noteId: noteId, mapTitle: mapTitle);
  }

  /// Any later arrival (Back to the map, a sidebar open, another tab) ends
  /// the chip, as does the tab no longer showing the note.
  void _onTabs(TabsState? previous, TabsState next) {
    final link = state;
    if (link != null &&
        next.arrivals == _arrivals &&
        next.activeNoteId == link.noteId) {
      return;
    }
    _stop();
    state = null;
  }

  void _stop() {
    _tabs?.close();
    _tabs = null;
  }
}

/// Whether [text] can title a note that `[[text]]` then reaches: not blank,
/// and none of `[ ] | ~`, which `WIKILINK_RE`'s title part does not hold
/// (link_extractor.rs). Turn into note and the picker's create row make no
/// note for other text: its link would not reach it.
bool mindMapLinkableTitle(String text) =>
    text.trim().isNotEmpty && !text.contains(RegExp(r'[\[\]|~\n]'));

/// The error snackbar's text when Turn into note's create of note [title]
/// was refused with [e] (R46): `A note called “<title>” already exists` for
/// a `title_conflict`, else the server's message (`mobileServerText`).
String mindMapCreateErrorText(MemexException e, String title) =>
    e.code == 'title_conflict'
    ? 'A note called “$title” already exists'
    : mobileServerText(e.message);

/// Turn into note's create (R46, D15): `notes.addNote` with the text of the
/// node at [path] of [doc] as the title, `turnIntoNoteBody(doc, path)` as
/// the body and no role. Gives the new note's id. Errors reach the caller.
Future<String> createNoteFromMindMapNode(
  NotesAccess notes,
  MindMapDocument doc,
  List<int> path,
) async {
  var node = doc.central;
  for (final i in path) {
    if (i < 0 || i >= node.children.length) {
      throw ArgumentError.value(path, 'path', 'no node');
    }
    node = node.children[i];
  }
  if (path.isEmpty) throw ArgumentError.value(path, 'path', 'central node');
  return notes.addNote(
    title: node.text,
    contentMd: turnIntoNoteBody(doc, path),
  );
}
