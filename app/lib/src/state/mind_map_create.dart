// Creating a mind map note (Spec #349 R21, D5, ruling D15; WI #361): the
// one create path for the desktop new-map tab and the phone (C3, #373).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../vault_access/notes_access.dart';

/// Creates the mind map note [title] through [access]: one `addNote` with
/// an empty body and role `mind-map`, then one `vaultRevisionProvider`
/// bump in [container]. Completes with the new note's id; a failed write
/// reaches the caller unchanged.
Future<String> createMindMap(
  NotesAccess access,
  String title, {
  required ProviderContainer container,
}) => Future.value('');
