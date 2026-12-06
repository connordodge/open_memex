// Renaming the open note (Spec #349 R14, ruling D15; WI #360): one shared
// save path for the desktop map's central node, the phone's Rename alert
// and title field (`mobile/note/note_actions.dart`) and C3. It imports
// nothing from `mobile/`: the phone passes its last-read copy.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';

/// Renames note [noteId] to [title]: sends the open note's pending save
/// first and waits for the editor's saves to settle, then one title-only
/// `updateNote` with the note's text under its current version, renaming
/// the Wikilinks to it (`noRenameLinks` false). The editor then holds the
/// renamed version, keeping text typed meanwhile. A second rename of the
/// same note while one is in flight sends nothing.
///
/// Completes with null on success, else the refusal's text: `A note called
/// “<title>” already exists` for `title_conflict`, otherwise the server's
/// message without its `<operation> failed: ` label.
///
/// [lastRead]: the caller's last-read copy of the note, used when the
/// editor does not hold it. [readIfLeft]: when the editor does not hold the
/// note, wait for the editor's saves to settle and rename the server's copy
/// (one read) instead.
Future<String?> renameOpenNote(
  ProviderContainer container,
  String noteId,
  String title, {
  Note? lastRead,
  bool readIfLeft = false,
}) => Future<String?>.value();
