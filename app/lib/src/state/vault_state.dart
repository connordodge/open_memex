import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cli/settings_cli.dart';
import '../db.dart';
import '../editor/conflict_merge.dart' show ConflictHunk;
import '../memex_cli.dart';
import 'settings.dart';
import 'vault_ref.dart';

export 'links_state.dart';
export 'note_state.dart';
export 'notes_list_state.dart';
export 'vault_ref.dart';

/// The open vault. `null` means no vault is open. It starts null: at launch
/// the last vault (`memex.last_vault`) reopens only through `memex vault
/// check` (`VaultOpenController.launchReopen`, #92), never directly.
final currentVaultProvider = StateProvider<VaultRef?>((_) => null);

/// SQLite read handle for the current vault. Null with no vault open and for
/// a hosted vault (it never opens SQLite).
final vaultDbProvider = Provider<VaultDb?>((ref) {
  final path = ref.watch(currentVaultProvider).localPath;
  if (path == null) return null;
  if (!VaultDb.isVault(path)) return null;
  final db = VaultDb.open(path);
  ref.onDispose(db.close);
  return db;
});

/// Memex CLI handle bound to the configured binary path.
final memexCliProvider = Provider<MemexCli?>((ref) {
  final binary = ref.watch(settingsProvider).memexBinaryPath;
  if (binary == null || binary.isEmpty) return null;
  return MemexCli(binaryPath: binary);
});

/// A monotonic counter that increments whenever the vault should be re-read
/// from disk. Bump it after every write.
final vaultRevisionProvider = StateProvider<int>((_) => 0);

/// What opening the current vault found (see [vaultOpenProvider]).
class VaultOpenState {
  const VaultOpenState({
    required this.schemaOutdated,
    this.smartFolderMaxDepth,
  });

  /// True when the vault is still below schema V5 after the open call (the
  /// configured `memex` is missing or too old to migrate it). The workspace
  /// shows the `vault-schema-outdated` banner.
  final bool schemaOutdated;

  /// The vault's `smart_folder_max_depth` setting from the open call, or null
  /// when the call failed or no `memex` binary is configured.
  final int? smartFolderMaxDepth;
}

/// The minimum vault schema this app reads in full.
const requiredVaultSchemaVersion = 6;

/// Opens the current vault: runs `memex settings get --key
/// smart_folder_max_depth` once per opened vault, which migrates an older
/// vault to the current schema through the CLI (the app's own handle is
/// read-only). On success it bumps [vaultRevisionProvider] so every read
/// re-runs against the migrated schema. Afterwards it re-reads the schema
/// version: below [requiredVaultSchemaVersion] means the vault is outdated
/// for this app.
///
/// Watches only the vault path, the database and the CLI, so later revision
/// bumps never re-run the call. Never throws: a missing or failing binary
/// yields a state, not an error.
final vaultOpenProvider = FutureProvider<VaultOpenState>((ref) async {
  final vault = ref.watch(currentVaultProvider);
  // Req 53: the server owns a hosted vault's schema: no `settings get`, no
  // schema check.
  if (vault is HostedVaultRef) {
    return const VaultOpenState(schemaOutdated: false);
  }
  final path = vault.localPath;
  final db = ref.watch(vaultDbProvider);
  final cli = ref.watch(memexCliProvider);
  if (path == null || db == null) {
    return const VaultOpenState(schemaOutdated: false);
  }
  int? maxDepth;
  if (cli != null) {
    try {
      maxDepth = await cli.getSetting(path, smartFolderMaxDepthKey);
    } on Exception {
      // MemexException (older memex, locked vault, …) or ProcessException
      // (binary missing): fall through to the schema check.
    }
  }
  if (maxDepth != null) {
    ref.read(vaultRevisionProvider.notifier).state++;
  }
  return VaultOpenState(
    schemaOutdated: db.schemaVersion() < requiredVaultSchemaVersion,
    smartFolderMaxDepth: maxDepth,
  );
});

/// True when the open vault has every V5 table. V5 reads (daily notes,
/// review, Smart Folders) return empty while it is false instead of throwing.
/// Re-probed on every vault revision and when the open call completes, so a
/// pre-migration `false` is never cached. Always true for a hosted vault:
/// the server owns its migrations (D12a).
final vaultV5ReadyProvider = Provider<bool>((ref) {
  if (ref.watch(currentVaultProvider) is HostedVaultRef) return true;
  ref.watch(vaultRevisionProvider);
  ref.watch(vaultOpenProvider);
  final db = ref.watch(vaultDbProvider);
  if (db == null) return false;
  return db.hasTables(VaultDb.v5TableNames);
});

/// True when the open vault has every V6 table and the V6 `tags` columns
/// (`origin`, `first_line`). V6 reads return safe defaults while it is
/// false. Re-probed like [vaultV5ReadyProvider]; always true for a hosted
/// vault (the server owns its migrations, D12a).
final vaultV6ReadyProvider = Provider<bool>((ref) {
  if (ref.watch(currentVaultProvider) is HostedVaultRef) return true;
  ref.watch(vaultRevisionProvider);
  ref.watch(vaultOpenProvider);
  final db = ref.watch(vaultDbProvider);
  if (db == null) return false;
  return db.hasTables(VaultDb.v6TableNames) &&
      db.hasColumns('tags', VaultDb.v6TagColumns);
});

/// True when the open local vault has the V8 `notes.agent_read_only` column
/// and the `note_revisions` table (D16, D17). Re-probed like
/// [vaultV6ReadyProvider] on every vault revision and when the open call
/// completes, never caching a pre-migration `false`. False with no database,
/// so always false for a hosted vault: a hosted vault's gate is its `/info`
/// `schema_version` (`agentEditsAvailableProvider`).
final vaultV8ReadyProvider = Provider<bool>((ref) {
  if (ref.watch(currentVaultProvider) is HostedVaultRef) return false;
  ref.watch(vaultRevisionProvider);
  ref.watch(vaultOpenProvider);
  final db = ref.watch(vaultDbProvider);
  if (db == null) return false;
  return db.hasColumns('notes', VaultDb.v8NoteColumns) &&
      db.hasTables(VaultDb.v8TableNames);
});

/// The currently selected note id (or null).
final selectedNoteIdProvider = StateProvider<String?>((_) => null);

/// Whether the right (Connections) panel is visible. Lives here so the
/// Workspace shell and the canvas zoom-in path can both reach it.
final rightPanelOpenProvider = StateProvider<bool>((_) => true);

enum SaveStatus { idle, dirty, saving, clean, error, conflict }

class EditorStateValue {
  const EditorStateValue({
    required this.title,
    required this.contentMd,
    required this.status,
    this.errorMessage,
    this.lastSavedVersion,
    this.conflictServerText,
    this.conflictServerVersion,
    this.conflictHunks = const [],
    this.mindMap,
    this.baseMindMap,
    this.externalRevision = 0,
  });
  final String title;
  final String contentMd;
  final SaveStatus status;
  final String? errorMessage;
  final int? lastSavedVersion;

  /// In a non-daily conflict (a line changed on both sides): the server's
  /// body the merge met. Null whenever [status] is not
  /// [SaveStatus.conflict].
  final String? conflictServerText;

  /// The server version of [conflictServerText].
  final int? conflictServerVersion;

  /// The conflicting places of that merge, in note order. Empty whenever
  /// [status] is not [SaveStatus.conflict].
  final List<ConflictHunk> conflictHunks;

  /// The editor's current `mind_map` object (Spec #349 TD6); null when the
  /// note has none.
  final Map<String, Object?>? mindMap;

  /// The `mind_map` as last loaded or saved (write-through: a landed save
  /// stores the [mindMap] it sent); null when the note has none.
  final Map<String, Object?>? baseMindMap;

  /// Bumped exactly when the controller applies a change this device did
  /// not send (D9, L22); monotonic for the controller's life.
  final int externalRevision;

  /// A copy with the given fields replaced. The conflict data
  /// ([conflictServerText], [conflictServerVersion], [conflictHunks]) is
  /// cleared whenever the copy's status is not [SaveStatus.conflict], even
  /// when given in the same call; while the status stays conflict it is
  /// kept unless replaced. [clearConflict] clears it whatever the status,
  /// as [clearError] does the message (a conflict with no merge data).
  EditorStateValue copyWith({
    String? title,
    String? contentMd,
    SaveStatus? status,
    String? errorMessage,
    bool clearError = false,
    int? lastSavedVersion,
    String? conflictServerText,
    int? conflictServerVersion,
    List<ConflictHunk>? conflictHunks,
    bool clearConflict = false,
    (Map<String, Object?>?,)? mindMap,
    (Map<String, Object?>?,)? baseMindMap,
    int? externalRevision,
  }) {
    final next = status ?? this.status;
    final inConflict = next == SaveStatus.conflict && !clearConflict;
    return EditorStateValue(
      title: title ?? this.title,
      contentMd: contentMd ?? this.contentMd,
      status: next,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastSavedVersion: lastSavedVersion ?? this.lastSavedVersion,
      conflictServerText: inConflict
          ? conflictServerText ?? this.conflictServerText
          : null,
      conflictServerVersion: inConflict
          ? conflictServerVersion ?? this.conflictServerVersion
          : null,
      conflictHunks: inConflict
          ? conflictHunks ?? this.conflictHunks
          : const [],
      mindMap: mindMap == null ? this.mindMap : mindMap.$1,
      baseMindMap: baseMindMap == null ? this.baseMindMap : baseMindMap.$1,
      externalRevision: externalRevision ?? this.externalRevision,
    );
  }
}
