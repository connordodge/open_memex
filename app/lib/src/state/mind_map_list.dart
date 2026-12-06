// WI #371 (C1) / #361 (A7), Spec #349 TD8, D5, D8: the open vault's mind
// maps, shared by the phone's Maps tab and the desktop sidebar section.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';
import '../mind_map/mind_map_document.dart' show mindMapRole;
import '../vault_access/vault_scoped.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The open vault's mind maps: `access.notes.listNotes(limit: 200, role:
/// 'mind-map')`, kept to the rows whose `role` is `mind-map` (TD8: an older
/// server ignores `?role=`), in the order the access answers (most recently
/// edited first), stamped with the vault they were read for. Reads again on
/// every `vaultRevisionProvider` bump and on a vault switch.
final mindMapsAsyncProvider = FutureProvider<VaultScoped<List<NoteListItem>>>((
  ref,
) async {
  ref.watch(vaultRevisionProvider);
  final vault = ref.watch(currentVaultProvider);
  final access = ref.watch(vaultAccessProvider);
  if (access == null) return VaultScoped(vault, const []);
  final notes = await access.notes.listNotes(limit: 200, role: mindMapRole);
  return VaultScoped(vault, [
    for (final note in notes)
      if (note.role == mindMapRole) note,
  ]);
});
