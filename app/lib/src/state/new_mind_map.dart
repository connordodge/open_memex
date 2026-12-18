// The virtual new-map tab's first commit (Spec #349 R20-R22, R54, R55, TD7;
// WI #361): `New mind map` shows a map that does not exist yet
// (`VirtualMindMapTab`). Its first committed, non-empty title (Return,
// Tab, or leaving the tab) creates the note with `createMindMap` (D15);
// edits made meanwhile are held by the map's controller and handed to the
// new note's controller once the note exists ([mindMapHandoffsProvider]).
// A refusal (a duplicate title, an older CLI) leaves the map virtual with
// the message under its central node; an unreachable server shows its
// snackbar and leaves it as it was.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../memex_cli.dart' show MemexException;
import '../vault_access/errors.dart';
import 'mind_map_controller.dart';
import 'mind_map_create.dart';
import 'mind_map_support.dart';
import 'note_rename.dart' show noteTitleTakenMessage;
import 'tabs_state.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The typed title of one virtual map and what its last commit gave.
class NewMindMapDraft {
  /// The title last committed (and the one to show again after a refusal).
  String title = '';

  /// The refusal under the central node, or null.
  String? error;

  /// A create is in flight: a second commit sends nothing.
  bool busy = false;
}

/// The open vault's virtual maps' drafts, by virtual id. Empty for each
/// vault opened.
final _draftsProvider = Provider<Map<String, NewMindMapDraft>>((ref) {
  ref.watch(currentVaultProvider);
  return {};
});

/// The handoffs of maps just created, by note id (TD7): the note's host
/// gives it to the note's controller once the editor shows the note
/// (`MindMapController.takeOver`). Empty for each vault opened.
final mindMapHandoffsProvider = Provider<Map<String, MindMapHandoff>>((ref) {
  ref.watch(currentVaultProvider);
  return {};
});

/// The draft of virtual map [virtualId].
NewMindMapDraft newMindMapDraft(
  ProviderContainer container,
  String virtualId,
) =>
    container.read(_draftsProvider).putIfAbsent(virtualId, NewMindMapDraft.new);

/// What a commit of a virtual map's title came to.
enum NewMindMapOutcome {
  /// The note exists and every tab entry of the virtual map shows it.
  created,

  /// Refused: the draft's [NewMindMapDraft.error] says why; nothing exists.
  refused,

  /// Not sent or not answered (no vault access, an unreachable server, whose
  /// snackbar shows): nothing exists and nothing more shows.
  kept,

  /// Another commit of the map is in flight: nothing was sent.
  busy,
}

/// Creates the map virtual map [virtualId] stands for, titled [title] (R21):
/// one `createMindMap`. On success the map's controller hands what it held
/// to the new note ([mindMapHandoffsProvider]), with the central node
/// selected when [selectCentral], and every tab entry of the virtual map
/// becomes the note. A commit while another is in flight sends nothing
/// (the busy guard). [messenger] shows the unreachable server's snackbar.
/// [show] shows the created note in place of the desktop's tabs (the
/// phone's new-map screen, #373): it says whether something will show the
/// note soon, to take the handoff over.
Future<NewMindMapOutcome> commitNewMindMap(
  ProviderContainer container,
  String virtualId,
  String title, {
  ScaffoldMessengerState? messenger,
  bool selectCentral = false,
  bool Function(String noteId)? show,
}) async {
  final draft = newMindMapDraft(container, virtualId);
  if (draft.busy) return NewMindMapOutcome.busy;
  final access = container.read(vaultAccessProvider);
  if (access == null) return NewMindMapOutcome.kept;
  final vault = container.read(currentVaultProvider);
  draft
    ..busy = true
    ..title = title
    ..error = null;
  // What the map holds meanwhile (TD7) outlives a tab that navigates off
  // the map before the create lands.
  final release = container
      .read(mindMapRetainsProvider.notifier)
      .retainMindMap(virtualId);
  try {
    final id = await guardVaultWriteTo(
      messenger,
      () => createMindMap(access.notes, title, container: container),
    );
    if (id == null) return NewMindMapOutcome.kept;
    // Another vault opened meanwhile: its tabs never showed this map.
    if (container.read(currentVaultProvider) != vault) {
      return NewMindMapOutcome.created;
    }
    final map = container.read(mindMapControllerProvider(virtualId).notifier);
    if (selectCentral) map.select(const []);
    final handoff = map.handOff();
    final handoffs = container.read(mindMapHandoffsProvider);
    if (handoff != null) handoffs[id] = handoff;
    container.read(_draftsProvider).remove(virtualId);
    final shown =
        show?.call(id) ??
        container
            .read(tabsProvider.notifier)
            .resolveVirtualMindMap(virtualId: virtualId, noteId: id);
    // No tab holds the map any more (its tab closed): nothing will show the
    // note soon, so nothing waits to take the handoff over.
    if (!shown) handoffs.remove(id);
    return NewMindMapOutcome.created;
  } on MemexException catch (e) {
    draft.error = _refusal(e, title);
    return NewMindMapOutcome.refused;
  } on Object catch (e) {
    draft.error = '$e';
    return NewMindMapOutcome.refused;
  } finally {
    draft.busy = false;
    release();
  }
}

/// Discards virtual map [virtualId] (Esc after a refused first title, R22):
/// its entries leave every tab and its draft goes.
void discardNewMindMap(ProviderContainer container, String virtualId) {
  container.read(_draftsProvider).remove(virtualId);
  container.read(tabsProvider.notifier).discardVirtualMindMap(virtualId);
}

/// The text a refused create of [title] shows under the central node: the
/// duplicate title (R22), an older CLI's role refusal (R55), else the
/// server's message without its `<operation> failed: ` label.
String _refusal(MemexException e, String title) {
  if (e.code == 'title_conflict') return noteTitleTakenMessage(title);
  if (isMindMapUnsupported(e)) return kUpdateMemexForMindMaps;
  return e.message.replaceFirst(RegExp(r'^[A-Za-z][A-Za-z _-]* failed: '), '');
}
