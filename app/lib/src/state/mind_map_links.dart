// Links from a mind map (Spec #349 R44-R46, D15; WI #362): the back chip's
// state (the map a note was just opened from, in the same tab) and Turn into
// note's create, which the phone's map (C4, #374) calls too.
//
// SKELETON (test(362)): signatures only; the behaviour is the implementer's.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';
import '../mind_map/mind_map_document.dart';
import '../vault_access/notes_access.dart';

/// Note [noteId] was just opened from map [mapId]'s link chip in the same
/// tab (R45): its toolbar shows the back chip `← <map title>`.
@immutable
class MindMapBackLink {
  const MindMapBackLink({required this.mapId, required this.noteId});

  final String mapId;
  final String noteId;
}

/// The back chip's state: null while no chip shows. Set by a same-tab open
/// from a map's link chip; cleared at the next arrival anywhere else.
final mindMapBackLinkProvider =
    NotifierProvider<MindMapBackLinkNotifier, MindMapBackLink?>(
      MindMapBackLinkNotifier.new,
    );

class MindMapBackLinkNotifier extends Notifier<MindMapBackLink?> {
  @override
  MindMapBackLink? build() => null;

  /// Note [noteId] was just opened in the same tab from map [mapId]'s link
  /// chip.
  void openedFromMap({required String mapId, required String noteId}) {}
}

/// The error snackbar's text when Turn into note's create of note [title]
/// was refused with [e] (R46): `A note called “<title>” already exists` for
/// a `title_conflict`, else the server's message (`mobileServerText`).
String mindMapCreateErrorText(MemexException e, String title) => '';

/// Turn into note's create (R46, D15): `notes.addNote` with the text of the
/// node at [path] of [doc] as the title, `turnIntoNoteBody(doc, path)` as
/// the body and no role. Gives the new note's id. Errors reach the caller.
Future<String> createNoteFromMindMapNode(
  NotesAccess notes,
  MindMapDocument doc,
  List<int> path,
) => Future.value('');
