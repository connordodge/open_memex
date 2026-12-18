// Renaming the open note (Spec #349 R14, ruling D15; WI #360): one shared
// save path for the desktop map's central node, the phone's Rename alert
// and title field (`mobile/note/note_actions.dart`) and C3. It imports
// nothing from `mobile/`: the phone passes its last-read copy.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';
import '../memex_cli.dart' show MemexException;
import 'editor_controller.dart';
import 'pending_saves.dart';
import 'topic_actions.dart' show saveFirstFailedMessage;
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The notes a rename (or the phone's delete) is running for: a second
/// write of the same note while one is in flight sends nothing (two
/// presses, one request). One guard for every caller (D15).
final Set<String> noteWritesInFlight = {};

/// The refusal text of a rename to [title] that another note already has
/// (the server's `title_conflict`, L14).
String noteTitleTakenMessage(String title) =>
    'A note called “$title” already exists';

/// The server's message of a refused write [message], without the
/// `'<operation> failed: '` label `MemexException.fromC1` adds.
String _serverText(String message) =>
    message.replaceFirst(RegExp(r'^[A-Za-z][A-Za-z _-]* failed: '), '');

/// The default refusal text of [error]: the server's message without its
/// operation label, else the error itself.
String _describe(Object error) => switch (error) {
  MemexException(:final message) => _serverText(message),
  _ => '$error',
};

/// Renames note [noteId] to [title]: sends the open note's pending save
/// first and waits for the editor's saves to settle, then one title-only
/// `updateNote` with the note's text under its current version, renaming
/// the Wikilinks to it (`noRenameLinks` false). The editor then holds the
/// renamed version, keeping text typed meanwhile. A second rename of the
/// same note while one is in flight sends nothing.
///
/// Completes with null on success, else the refusal's text: `A note called
/// “<title>” already exists` for `title_conflict`, otherwise the server's
/// message without its `<operation> failed: ` label ([describeError] words
/// the other errors, e.g. the phone's "Needs a connection").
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
  String Function(Object error)? describeError,
}) async {
  if (!noteWritesInFlight.add(noteId)) return null;
  try {
    final access = container.read(vaultAccessProvider);
    final vault = container.read(currentVaultProvider);
    final editor = container.read(editorControllerProvider.notifier);
    if (access == null) return null;
    if (editor.activeNoteId == noteId) {
      editor.flushPendingSave();
      if (vault != null) await editor.savesSettled(vault);
      final status = container.read(editorControllerProvider).status;
      if (editor.activeNoteId == noteId &&
          status != SaveStatus.clean &&
          status != SaveStatus.idle) {
        return saveFirstFailedMessage;
      }
    }
    final Note? note;
    if (readIfLeft && editor.activeNoteId != noteId) {
      // A note the person left: rename the server's copy once the save
      // the leaving flushed has landed, not the copy last read (its text
      // and version are older than that save's).
      if (vault != null) await editor.savesSettled(vault);
      if (container.read(currentVaultProvider) != vault) return null;
      if (vault is HostedVaultRef &&
          container
                  .read(pendingSaveQueueProvider.notifier)
                  .entryFor(vault, noteId) !=
              null) {
        return saveFirstFailedMessage;
      }
      note = await access.notes.getNote(noteId);
    } else {
      note = _held(container, noteId, lastRead);
    }
    if (note == null) return null;
    final result = await access.notes.updateNote(
      noteId: noteId,
      expectedVersion: note.version,
      title: title,
      contentMd: note.contentMd,
    );
    if (editor.activeNoteId == noteId) {
      // Text typed while the rename was in flight stays, on top of the
      // renamed version (the person may be back on a note left).
      final typed = container.read(editorControllerProvider).contentMd;
      editor.loadNote(
        Note(
          id: noteId,
          title: title,
          contentMd: note.contentMd,
          frontmatter: note.frontmatter,
          version: result.version,
          createdAt: note.createdAt,
          updatedAt: result.updatedAt,
          tags: note.tags,
          footerTags: note.footerTags,
        ),
      );
      if (typed != note.contentMd) editor.onContentChanged(typed);
    }
    container.read(vaultRevisionProvider.notifier).state++;
    return null;
  } on MemexException catch (e) {
    if (e.code == 'title_conflict') return noteTitleTakenMessage(title);
    return (describeError ?? _describe)(e);
  } on Object catch (e) {
    return (describeError ?? _describe)(e);
  } finally {
    noteWritesInFlight.remove(noteId);
  }
}

/// Note [noteId] as the editor holds it (its title, text, base version and
/// `mind_map`), else [lastRead]; null when neither knows it.
Note? _held(ProviderContainer container, String noteId, Note? lastRead) {
  final editor = container.read(editorControllerProvider.notifier);
  if (editor.activeNoteId != noteId) return lastRead;
  final shown = container.read(editorControllerProvider);
  final version = shown.lastSavedVersion ?? lastRead?.version;
  if (version == null) return lastRead;
  return Note(
    id: noteId,
    title: shown.title,
    contentMd: shown.contentMd,
    frontmatter: _withMindMap(lastRead?.frontmatter ?? '{}', shown.mindMap),
    version: version,
    createdAt: lastRead?.createdAt ?? 0,
    updatedAt: lastRead?.updatedAt ?? 0,
    tags: lastRead?.tags ?? const [],
    footerTags: lastRead?.footerTags ?? const [],
  );
}

/// [frontmatter] with the editor's `mind_map` [mindMap], so loading the
/// renamed note keeps the map's view state (none: [frontmatter] as it is).
String _withMindMap(String frontmatter, Map<String, Object?>? mindMap) {
  if (mindMap == null) return frontmatter;
  try {
    final decoded = jsonDecode(frontmatter);
    if (decoded is! Map<String, Object?>) return frontmatter;
    return jsonEncode({...decoded, 'mind_map': mindMap});
  } on FormatException {
    return frontmatter;
  }
}
