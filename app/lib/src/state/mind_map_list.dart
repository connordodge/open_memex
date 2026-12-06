// The open vault's mind maps (Spec #349 R74, TD8, D8; WIs #361, #371).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart' show NoteListItem;
import '../mind_map/mind_map_document.dart' show mindMapRole;
import '../vault_access/vault_scoped.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The open vault's mind map notes, newest first: `listNotes(role:
/// 'mind-map')`, keeping only the rows whose `role` is `mind-map` (an older
/// server ignores `?role=`). Re-read on every `vaultRevisionProvider` bump.
final mindMapsAsyncProvider = FutureProvider<VaultScoped<List<NoteListItem>>>((
  ref,
) async {
  ref.watch(vaultRevisionProvider);
  final vault = ref.watch(currentVaultProvider);
  final access = ref.watch(vaultAccessProvider);
  if (access == null) return VaultScoped(vault, const <NoteListItem>[]);
  final rows = await access.notes.listNotes(role: mindMapRole);
  return VaultScoped(vault, [
    for (final r in rows)
      if (r.role == mindMapRole) r,
  ]);
});
