// WI #263 (B6, Spec #248 Req 43, 44, 44a, 44b; L26): the state behind the
// Mobile app's note actions (new note, rename, delete) and the note deleted
// elsewhere notice.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../hosted_connection_state.dart';
import '../hosted_identity.dart';
import '../vault_state.dart';

/// "Needs a connection to [server]" (Req 44a): what a disabled create,
/// rename or delete shows.
String mobileNeedsConnection(String server) => 'Needs a connection to $server';

/// Why the open vault's note writes (create, rename, delete) are disabled:
/// "Needs a connection to `<server>`" while the open hosted vault's server is
/// unreachable (Req 44a, L26), else null. Text edits still queue meanwhile.
final mobileWritesBlockedProvider = Provider<String?>((ref) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return null;
  final status = ref.watch(hostedConnectionStatusProvider(vault.serverId));
  if (status != HostedConnectionStatus.unreachable) return null;
  return mobileNeedsConnection(
    ref.watch(hostedServerNameProvider(vault.serverId)),
  );
});

/// The ids of the open vault's notes the server answered `not_found` for
/// while they were open in the editor (Req 44b): each shows the deleted
/// notice until the person closes it. Empty again after a vault switch.
final mobileDeletedNotesProvider = StateProvider<Set<String>>((ref) {
  ref.watch(currentVaultProvider);
  return const {};
});

/// Whether note [noteId] shows the deleted notice.
final mobileNoteDeletedProvider = Provider.family<bool, String>(
  (ref, noteId) => ref.watch(mobileDeletedNotesProvider).contains(noteId),
);

/// The note just created (New note, or an unresolved Wikilink's Create):
/// the next read view of it shows the editor instead. Null when none.
final mobileEditOnOpenProvider = StateProvider<String?>((ref) => null);

/// The server's message of a refused write [message], without the
/// `'<operation> failed: '` label `MemexException.fromC1` adds (as the
/// hosted open's `_serverText`).
String mobileServerText(String message) =>
    message.replaceFirst(RegExp(r'^[A-Za-z][A-Za-z _-]* failed: '), '');
