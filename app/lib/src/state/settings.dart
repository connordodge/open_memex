import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../memex_cli.dart';
import 'app_platform.dart';
import 'backup_models.dart';
import 'backup_schedule.dart';
import 'token_store.dart';
import 'vault_ref.dart';

/// A saved vault server (D18): an opaque [id] minted once when the server is
/// first saved, a [name] and a [url]. Editing the name or URL keeps the id, so
/// hosted recents and the Keychain item stay attached. The access token is
/// never part of this model: it lives only in the [TokenStore], under [id].
class SavedServer {
  const SavedServer({required this.id, required this.name, required this.url});

  final String id;
  final String name;
  final String url;
}

class AppSettings {
  /// [recentVaults] and [lastVault] seed local-only typed recents when
  /// [recentRefs] / [lastVaultRef] aren't given (today's local-path form).
  AppSettings({
    required this.memexBinaryPath,
    List<String>? recentVaults,
    String? lastVault,
    List<VaultRef>? recentRefs,
    VaultRef? lastVaultRef,
    List<SavedServer>? savedServers,
    Map<String, VaultBackupSettings>? vaultBackups,
    Map<VaultRef, List<DesktopDestination>>? desktopDestinations,
    this.checkSpelling = true,
    this.checkGrammar = true,
    this.tableBarNudgeShown = false,
    this.mindMapHintTabs = 0,
    this.mindMapHintReturns = 0,
    this.mindMapKeyHintsHidden = false,
  }) : recentRefs = List.unmodifiable(
         recentRefs ??
             [
               for (final p in recentVaults ?? const <String>[])
                 LocalVaultRef(p),
             ],
       ),
       lastVaultRef =
           lastVaultRef ??
           (lastVault == null ? null : LocalVaultRef(lastVault)),
       savedServers = List.unmodifiable(savedServers ?? const <SavedServer>[]),
       vaultBackups = Map.unmodifiable(
         vaultBackups ?? const <String, VaultBackupSettings>{},
       ),
       desktopDestinations = Map.unmodifiable(
         desktopDestinations ?? const <VaultRef, List<DesktopDestination>>{},
       );

  final String? memexBinaryPath;

  /// Typed recents (D18), local and hosted combined, most recent first, at
  /// most 8. A hosted entry is identified by saved-server id + vault name.
  final List<VaultRef> recentRefs;

  /// The typed last vault, or null.
  final VaultRef? lastVaultRef;

  /// Saved vault servers, in the order they were first saved.
  final List<SavedServer> savedServers;

  /// Per-vault backup settings (D22), keyed by the local vault path as
  /// opened. Unmodifiable. Absent key = the defaults.
  final Map<String, VaultBackupSettings> vaultBackups;

  /// Each vault's desktop destinations (Spec #197 R68, D14), in order: a
  /// local vault keyed by its path (`memex.local_vault_backups`), a hosted
  /// one by server id and vault name (`memex.hosted_vault_backups`). A
  /// stored `[]` is an entry. Unmodifiable; the controller stores each list
  /// unmodifiable too.
  final Map<VaultRef, List<DesktopDestination>> desktopDestinations;

  /// Spelling is checked while typing (Spec #392 req 19).
  final bool checkSpelling;

  /// Grammar is checked with spelling. The stored value; it takes effect
  /// only while [checkSpelling] is on (see `spellCheckFlagsProvider`).
  final bool checkGrammar;

  /// Whether the mobile keyboard bar's one-time nudge has played on this
  /// install (Spec #327 R23, TD6). Absent = not yet.
  final bool tableBarNudgeShown;

  /// How many times Tab added a node in a mind map, counted towards hiding
  /// the key-hint strip for good (Spec #349 R32). Absent = 0.
  final int mindMapHintTabs;

  /// How many times Return added a node in a mind map (R32). Absent = 0.
  final int mindMapHintReturns;

  /// Whether the mind map key-hint strip is hidden (R32): set once Tab and
  /// Return each added a node 3 times, toggled by ⌘/. Absent = shown.
  final bool mindMapKeyHintsHidden;

  /// The local paths in [recentRefs], in order. Hosted entries are left out.
  late final List<String> recentVaults = List.unmodifiable([
    for (final r in recentRefs)
      if (r is LocalVaultRef) r.path,
  ]);

  /// The last vault's folder while it is local; null while it is hosted.
  String? get lastVault => lastVaultRef.localPath;

  /// [recentVaults] / [lastVault] replace the typed values with local refs
  /// when the typed ones aren't given.
  AppSettings copyWith({
    String? memexBinaryPath,
    List<String>? recentVaults,
    String? lastVault,
    bool clearLastVault = false,
    List<VaultRef>? recentRefs,
    VaultRef? lastVaultRef,
    List<SavedServer>? savedServers,
    Map<String, VaultBackupSettings>? vaultBackups,
    Map<VaultRef, List<DesktopDestination>>? desktopDestinations,
    bool? checkSpelling,
    bool? checkGrammar,
    bool? tableBarNudgeShown,
    int? mindMapHintTabs,
    int? mindMapHintReturns,
    bool? mindMapKeyHintsHidden,
  }) => AppSettings(
    memexBinaryPath: memexBinaryPath ?? this.memexBinaryPath,
    recentRefs:
        recentRefs ??
        (recentVaults == null
            ? this.recentRefs
            : [for (final p in recentVaults) LocalVaultRef(p)]),
    lastVaultRef: clearLastVault
        ? null
        : (lastVaultRef ??
              (lastVault == null
                  ? this.lastVaultRef
                  : LocalVaultRef(lastVault))),
    savedServers: savedServers ?? this.savedServers,
    vaultBackups: vaultBackups ?? this.vaultBackups,
    desktopDestinations: desktopDestinations ?? this.desktopDestinations,
    checkSpelling: checkSpelling ?? this.checkSpelling,
    checkGrammar: checkGrammar ?? this.checkGrammar,
    tableBarNudgeShown: tableBarNudgeShown ?? this.tableBarNudgeShown,
    mindMapHintTabs: mindMapHintTabs ?? this.mindMapHintTabs,
    mindMapHintReturns: mindMapHintReturns ?? this.mindMapHintReturns,
    mindMapKeyHintsHidden: mindMapKeyHintsHidden ?? this.mindMapKeyHintsHidden,
  );
}

/// The form two vault server URLs are compared in: scheme and host
/// lowercased, a default port (80 for `http`, 443 for `https`) dropped and a
/// trailing `/` stripped. The path keeps its case.
String normalizeServerUrl(String url) {
  final trimmed = url.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return _stripTrailingSlash(trimmed);
  }
  final scheme = uri.scheme.toLowerCase();
  final defaultPort = switch (scheme) {
    'http' => 80,
    'https' => 443,
    _ => null,
  };
  final port = uri.hasPort && uri.port != defaultPort ? ':${uri.port}' : '';
  final query = uri.hasQuery ? '?${uri.query}' : '';
  return '$scheme://${uri.host.toLowerCase()}$port'
      '${_stripTrailingSlash(uri.path)}$query';
}

String _stripTrailingSlash(String s) =>
    s.endsWith('/') ? s.substring(0, s.length - 1) : s;

class SettingsController extends StateNotifier<AppSettings> {
  SettingsController._(this._prefs, this._tokens, AppSettings initial)
    : super(initial);

  final SharedPreferences _prefs;
  final TokenStore _tokens;

  static const _kBinary = 'memex.binary_path';

  // Today's keys: read once by the migration, never deleted, and kept as a
  // local-only mirror so older builds keep their local recents.
  static const _kRecents = 'memex.recent_vaults';
  static const _kLast = 'memex.last_vault';

  // The typed keys (D18). [_kRecentRefs] existing means the migration ran.
  static const _kRecentRefs = 'memex.recent_refs';
  static const _kLastRef = 'memex.last_vault_ref';
  static const _kServers = 'memex.vault_servers';

  // Per-vault backup settings (D22): a JSON object, vault path -> toJson.
  // Since Spec #197 it is read by [AppSettings.vaultBackups] and by the
  // one-time migration to [_kLocalDestinations]. Only [setVaultBackup] and
  // [removeVaultBackup] write it; load never does, so a rolled-back build
  // still finds its single destination.
  static const _kVaultBackups = 'memex.vault_backups';

  // Desktop destinations (Spec #197 R68, D14):
  // `{"format":1,"vaults":{path:[dest]}}` and
  // `{"format":1,"servers":{serverId:{vaultName:[dest]}}}`.
  static const _kLocalDestinations = 'memex.local_vault_backups';
  static const _kHostedDestinations = 'memex.hosted_vault_backups';
  static const _destinationsFormat = 1;

  // App-wide spelling flags (Spec #392 req 19). Absent = on.
  static const _kCheckSpelling = 'memex.check_spelling';
  static const _kCheckGrammar = 'memex.check_grammar';

  // Whether the mobile keyboard bar's one-time nudge played on this install
  // (Spec #327 R23, TD6). Absent = not yet.
  static const _kTableBarNudgeShown = 'memex.table_bar_nudge_shown';

  // The mind map key-hint strip (Spec #349 R32): how many times Tab and
  // Return added a node, and whether the strip is hidden. Absent = 0, shown.
  static const _kMindMapHintTabs = 'memex.mind_map_hint_tabs';
  static const _kMindMapHintReturns = 'memex.mind_map_hint_returns';
  static const _kMindMapKeyHintsHidden = 'memex.mind_map_key_hints_hidden';

  static const _maxRecents = 8;

  /// Loads settings. [tokenStore] keeps the saved servers' access tokens
  /// (default: [platformTokenStore] of [platform], the macOS Keychain on
  /// desktop and the iOS Keychain on ios).
  static Future<SettingsController> load({
    TokenStore? tokenStore,
    AppPlatform platform = AppPlatform.desktop,
    String? executablePath,
    bool Function(String path)? exists,
    String? home,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    // A picked path that no longer exists is skipped, never removed from
    // prefs, so it works again if the file comes back.
    final binary = MemexCli.autodiscover(
      executablePath: executablePath,
      exists: exists,
      home: home,
      picked: prefs.getString(_kBinary),
    );

    final List<VaultRef> refs;
    final VaultRef? last;
    if (prefs.containsKey(_kRecentRefs)) {
      refs = [
        for (final e in prefs.getStringList(_kRecentRefs) ?? const <String>[])
          ?_decodeRef(e),
      ];
      final lastText = prefs.getString(_kLastRef);
      last = lastText == null ? null : _decodeRef(lastText);
    } else {
      // One-time migration from today's keys, which stay in place.
      refs = [
        for (final p in prefs.getStringList(_kRecents) ?? const <String>[])
          LocalVaultRef(p),
      ].take(_maxRecents).toList();
      final oldLast = prefs.getString(_kLast);
      last = oldLast == null ? null : LocalVaultRef(oldLast);
      await prefs.setStringList(_kRecentRefs, refs.map(_encodeRef).toList());
      if (last != null) await prefs.setString(_kLastRef, _encodeRef(last));
    }

    final servers = [
      for (final e in prefs.getStringList(_kServers) ?? const <String>[])
        ?_decodeServer(e),
    ];

    // Desktop destinations. Each old `memex.vault_backups` path with no entry
    // under the new local key is migrated once, and the new key is written
    // at once; the old key is never written.
    final local = _decodeDestinationLists(
      _readStoredMap(prefs.get(_kLocalDestinations), 'vaults'),
    );
    final migrated = _migrateVaultBackups(
      prefs.get(_kVaultBackups),
      local.keys.toSet(),
    );
    final destinations = <VaultRef, List<DesktopDestination>>{
      for (final e in {...local, ...migrated}.entries)
        LocalVaultRef(e.key): e.value,
      ..._decodeHostedDestinations(prefs.get(_kHostedDestinations)),
    };
    if (migrated.isNotEmpty) {
      await prefs.setString(
        _kLocalDestinations,
        _encodeLocalDestinations(destinations),
      );
    }

    return SettingsController._(
      prefs,
      tokenStore ?? platformTokenStore(platform),
      AppSettings(
        memexBinaryPath: binary,
        recentRefs: refs,
        lastVaultRef: last,
        savedServers: servers,
        vaultBackups: _decodeVaultBackups(prefs.get(_kVaultBackups)),
        desktopDestinations: destinations,
        checkSpelling: _boolOrOn(prefs.get(_kCheckSpelling)),
        checkGrammar: _boolOrOn(prefs.get(_kCheckGrammar)),
        tableBarNudgeShown: prefs.get(_kTableBarNudgeShown) == true,
        mindMapHintTabs: _count(prefs.get(_kMindMapHintTabs)),
        mindMapHintReturns: _count(prefs.get(_kMindMapHintReturns)),
        mindMapKeyHintsHidden: prefs.get(_kMindMapKeyHintsHidden) == true,
      ),
    );
  }

  /// A stored flag: anything but a stored `false` (absent, or a value of
  /// the wrong type) reads as on.
  static bool _boolOrOn(Object? stored) => stored != false;

  /// A stored count: a non-negative int, else 0 (absent or the wrong type).
  static int _count(Object? stored) => stored is int && stored > 0 ? stored : 0;

  /// Saves [settings] for the local vault at [path] (the path as opened) and
  /// changes no other vault's entry or preference.
  Future<void> setVaultBackup(String path, VaultBackupSettings settings) async {
    final updated = {...state.vaultBackups, path: settings};
    await _prefs.setString(
      _kVaultBackups,
      jsonEncode({for (final e in updated.entries) e.key: e.value.toJson()}),
    );
    state = state.copyWith(vaultBackups: updated);
  }

  /// Removes the backup settings saved for the local vault at [path] and
  /// changes no other vault's entry; a no-op when there is none.
  Future<void> removeVaultBackup(String path) async {
    if (!state.vaultBackups.containsKey(path)) return;
    final updated = {...state.vaultBackups}..remove(path);
    await _prefs.setString(
      _kVaultBackups,
      jsonEncode({for (final e in updated.entries) e.key: e.value.toJson()}),
    );
    state = state.copyWith(vaultBackups: updated);
  }

  /// Stores [list] as [vault]'s whole desktop destination list and returns
  /// true. Returns false, storing nothing, when the list holds more than
  /// [maxDestinationsPerKind] (A0's [canAddDesktopDestination]) or the same
  /// place twice (A0's [isDuplicateDestination], within this vault's list),
  /// and false when the settings write throws or reports failure: [vault]'s
  /// previous list is then back in the state and no other vault's changes.
  /// An empty list is stored as `[]`, an entry, so the migration never brings
  /// a removed destination back.
  Future<bool> setDesktopDestinations(
    VaultRef vault,
    List<DesktopDestination> list,
  ) async {
    for (var i = 0; i < list.length; i++) {
      final before = list.sublist(0, i);
      if (!canAddDesktopDestination(before) ||
          isDuplicateDestination(list[i].place, before.map((d) => d.place))) {
        return false;
      }
    }
    try {
      return await _writeDesktopDestinations(
        {...state.desktopDestinations, vault: List.unmodifiable(list)},
        hosted: vault is HostedVaultRef,
        changed: [vault],
      );
    } catch (_) {
      return false;
    }
  }

  /// Removes [vault]'s desktop destination entry, `[]` included, changes no
  /// other vault's and returns true; true too when there is none. Returns
  /// false when the settings write throws or reports failure, with [vault]'s
  /// entry back in the state.
  Future<bool> removeDesktopDestinations(VaultRef vault) async {
    if (!state.desktopDestinations.containsKey(vault)) return true;
    try {
      return await _writeDesktopDestinations(
        {...state.desktopDestinations}..remove(vault),
        hosted: vault is HostedVaultRef,
        changed: [vault],
      );
    } catch (_) {
      return false;
    }
  }

  /// Makes [all] the state, then writes the hosted or the local desktop
  /// destination key from it, and returns whether the write succeeded. The
  /// state changes before the await, so a second write started while this
  /// one is in flight builds on this one's change instead of dropping it
  /// (SharedPreferences updates its cache before the await too).
  ///
  /// When the write throws (rethrown) or returns false, each vault in
  /// [changed] whose entry is still the one this write made gets its
  /// previous entry back; every other vault's entry, a concurrent write's
  /// included, stays as it is.
  Future<bool> _writeDesktopDestinations(
    Map<VaultRef, List<DesktopDestination>> all, {
    required bool hosted,
    required Iterable<VaultRef> changed,
  }) async {
    final before = state.desktopDestinations;
    final previous = {
      for (final vault in changed)
        if (before.containsKey(vault)) vault: before[vault]!,
    };
    state = state.copyWith(desktopDestinations: all);
    var saved = false;
    try {
      saved = await _prefs.setString(
        hosted ? _kHostedDestinations : _kLocalDestinations,
        hosted ? _encodeHostedDestinations(all) : _encodeLocalDestinations(all),
      );
    } finally {
      if (!saved) _restoreDesktopDestinations(all, previous, changed);
    }
    return saved;
  }

  /// Puts back [previous]'s entry (or no entry) for each vault in [changed]
  /// whose current entry is still the one [written] holds.
  void _restoreDesktopDestinations(
    Map<VaultRef, List<DesktopDestination>> written,
    Map<VaultRef, List<DesktopDestination>> previous,
    Iterable<VaultRef> changed,
  ) {
    final current = {...state.desktopDestinations};
    for (final vault in changed) {
      if (!identical(current[vault], written[vault])) continue;
      final old = previous[vault];
      if (old == null) {
        current.remove(vault);
      } else {
        current[vault] = old;
      }
    }
    state = state.copyWith(desktopDestinations: current);
  }

  /// Turns spelling checking on or off and persists it.
  Future<void> setCheckSpelling(bool value) async {
    await _prefs.setBool(_kCheckSpelling, value);
    state = state.copyWith(checkSpelling: value);
  }

  /// Turns grammar checking on or off and persists it.
  Future<void> setCheckGrammar(bool value) async {
    await _prefs.setBool(_kCheckGrammar, value);
    state = state.copyWith(checkGrammar: value);
  }

  /// Stores the mind map Tab count of the key-hint strip (R32).
  Future<void> setMindMapHintTabs(int value) async {
    await _prefs.setInt(_kMindMapHintTabs, value);
    state = state.copyWith(mindMapHintTabs: value);
  }

  /// Stores the mind map Return count of the key-hint strip (R32).
  Future<void> setMindMapHintReturns(int value) async {
    await _prefs.setInt(_kMindMapHintReturns, value);
    state = state.copyWith(mindMapHintReturns: value);
  }

  /// Stores whether the mind map key-hint strip is hidden (R32).
  Future<void> setMindMapKeyHintsHidden(bool value) async {
    await _prefs.setBool(_kMindMapKeyHintsHidden, value);
    state = state.copyWith(mindMapKeyHintsHidden: value);
  }

  /// Records whether the mobile keyboard bar's nudge played (Spec #327 R23)
  /// and persists it.
  Future<void> setTableBarNudgeShown(bool value) async {
    await _prefs.setBool(_kTableBarNudgeShown, value);
    state = state.copyWith(tableBarNudgeShown: value);
  }

  Future<void> setMemexBinary(String? path) async {
    if (path == null || path.isEmpty) {
      await _prefs.remove(_kBinary);
    } else {
      await _prefs.setString(_kBinary, path);
    }
    state = state.copyWith(memexBinaryPath: path);
  }

  Future<void> rememberVault(String path) => rememberRef(LocalVaultRef(path));

  Future<void> forgetVault(String path) => forgetRef(LocalVaultRef(path));

  Future<void> clearLastVault() async {
    await _prefs.remove(_kLastRef);
    await _prefs.remove(_kLast);
    state = state.copyWith(clearLastVault: true);
  }

  /// Puts [ref] first in the typed recents (no duplicate, capped at 8) and
  /// makes it the last vault.
  Future<void> rememberRef(VaultRef ref) async {
    final refs = [
      ref,
      ...state.recentRefs.where((r) => r != ref),
    ].take(_maxRecents).toList();
    await _writeRecents(refs);
    await _prefs.setString(_kLastRef, _encodeRef(ref));
    // The old key mirrors only local last vaults.
    if (ref is LocalVaultRef) await _prefs.setString(_kLast, ref.path);
    state = state.copyWith(recentRefs: refs, lastVaultRef: ref);
  }

  /// Drops [ref] from the typed recents, and clears the last vault if it was
  /// [ref].
  Future<void> forgetRef(VaultRef ref) async {
    final refs = state.recentRefs.where((r) => r != ref).toList();
    await _writeRecents(refs);
    // An older build must not reopen a local vault forgotten here.
    if (ref is LocalVaultRef && _prefs.getString(_kLast) == ref.path) {
      await _prefs.remove(_kLast);
    }
    if (state.lastVaultRef == ref) {
      await _prefs.remove(_kLastRef);
      state = state.copyWith(recentRefs: refs, clearLastVault: true);
    } else {
      state = state.copyWith(recentRefs: refs);
    }
  }

  /// Saves a vault server: name and URL in settings, [token] in the token
  /// store under the server's id. A URL that's already saved (after
  /// normalising) updates that server's name and token and keeps its id.
  Future<SavedServer> saveServer({
    required String name,
    required String url,
    required String token,
  }) async {
    final key = normalizeServerUrl(url);
    for (final s in state.savedServers) {
      if (normalizeServerUrl(s.url) == key) {
        return updateServer(s.id, name: name, token: token);
      }
    }
    final server = SavedServer(id: _mintServerId(), name: name, url: url);
    await _tokens.write(server.id, token);
    await _writeServers([...state.savedServers, server]);
    return server;
  }

  /// Edits the saved server [id]; the id never changes. A [url] that differs
  /// from the saved one (after normalising) also deletes the server's agent
  /// token entry ([agentTokenStoreId]) first (P8), before anything is
  /// written: a failed delete throws and leaves the old URL and access token
  /// saved, so the old server's agent token never pairs with the new URL.
  Future<SavedServer> updateServer(
    String id, {
    String? name,
    String? url,
    String? token,
  }) async {
    final old = state.savedServers.firstWhere(
      (s) => s.id == id,
      orElse: () => throw StateError('no saved vault server $id'),
    );
    final server = SavedServer(
      id: id,
      name: name ?? old.name,
      url: url ?? old.url,
    );
    if (url != null && normalizeServerUrl(url) != normalizeServerUrl(old.url)) {
      await _tokens.delete(agentTokenStoreId(id));
    }
    if (token != null) await _tokens.write(id, token);
    await _writeServers([
      for (final s in state.savedServers) s.id == id ? server : s,
    ]);
    return server;
  }

  /// Removes the saved server [id]: drops it, its hosted recents, the last
  /// vault if it was one of them and its hosted desktop destinations (P8),
  /// then deletes its access token and its agent token
  /// ([agentTokenStoreId]). Settings are written first, so a failed token
  /// delete (which still throws) never leaves the removed server saved; the
  /// agent token delete runs even when the access token delete throws.
  Future<void> removeServer(String id) async {
    bool onServer(VaultRef? r) => r is HostedVaultRef && r.serverId == id;

    await _writeServers(state.savedServers.where((s) => s.id != id).toList());
    final refs = state.recentRefs.where((r) => !onServer(r)).toList();
    await _writeRecents(refs);
    final clearLast = onServer(state.lastVaultRef);
    if (clearLast) await _prefs.remove(_kLastRef);
    state = state.copyWith(recentRefs: refs, clearLastVault: clearLast);
    if (state.desktopDestinations.keys.any(onServer)) {
      await _writeDesktopDestinations(
        {
          for (final e in state.desktopDestinations.entries)
            if (!onServer(e.key)) e.key: e.value,
        },
        hosted: true,
        changed: state.desktopDestinations.keys.where(onServer).toList(),
      );
    }
    try {
      await _tokens.delete(id);
    } finally {
      await _tokens.delete(agentTokenStoreId(id));
    }
  }

  /// Writes the typed recents and mirrors their local paths, in order, to
  /// today's recents key.
  Future<void> _writeRecents(List<VaultRef> refs) async {
    await _prefs.setStringList(_kRecentRefs, refs.map(_encodeRef).toList());
    await _prefs.setStringList(_kRecents, [
      for (final r in refs)
        if (r is LocalVaultRef) r.path,
    ]);
  }

  Future<void> _writeServers(List<SavedServer> servers) async {
    await _prefs.setStringList(_kServers, [
      for (final s in servers)
        jsonEncode({'id': s.id, 'name': s.name, 'url': s.url}),
    ]);
    state = state.copyWith(savedServers: servers);
  }

  /// An opaque, random server id, never derived from the URL or the access
  /// token.
  static String _mintServerId() => 'srv-${_randomHex()}';

  /// An opaque, random desktop destination id, minted once and stored.
  static String _mintDestinationId() => 'dst-${_randomHex()}';

  /// 16 random bytes as 32 hex digits.
  static String _randomHex() {
    final rng = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static String _encodeRef(VaultRef ref) => jsonEncode(switch (ref) {
    LocalVaultRef(:final path) => {'kind': 'local', 'path': path},
    HostedVaultRef(:final serverId, :final vaultName) => {
      'kind': 'hosted',
      'server': serverId,
      'vault': vaultName,
    },
  });

  static VaultRef? _decodeRef(String text) => switch (_tryDecode(text)) {
    {'kind': 'local', 'path': final String path} => LocalVaultRef(path),
    {
      'kind': 'hosted',
      'server': final String serverId,
      'vault': final String vaultName,
    } =>
      HostedVaultRef(serverId, vaultName),
    _ => null,
  };

  static SavedServer? _decodeServer(String text) => switch (_tryDecode(text)) {
    {
      'id': final String id,
      'name': final String name,
      'url': final String url,
    } =>
      SavedServer(id: id, name: name, url: url),
    _ => null,
  };

  /// The stored `memex.vault_backups` value. An absent, wrong-typed or
  /// malformed value is an empty map; a malformed entry drops only its vault.
  /// A stored `keep` outside 1-365 is clamped into range (the model only
  /// asserts it in debug builds).
  static Map<String, VaultBackupSettings> _decodeVaultBackups(Object? stored) {
    final decoded = _readOldVaultBackups(stored);
    if (decoded == null) return const {};
    final result = <String, VaultBackupSettings>{};
    for (final e in decoded.entries) {
      final key = e.key;
      if (key is! String) continue;
      // A malformed entry drops only this vault.
      final settings = _readVaultBackup(e.value);
      if (settings != null) result[key] = settings;
    }
    return result;
  }

  /// The stored `memex.vault_backups` value as a JSON object, or null when
  /// it is absent, wrong-typed or not a JSON object.
  static Map<Object?, Object?>? _readOldVaultBackups(Object? stored) {
    if (stored is! String) return null;
    final decoded = _tryDecode(stored);
    return decoded is Map ? decoded : null;
  }

  /// One stored `memex.vault_backups` entry, or null when it is malformed. A
  /// `keep` outside 1-365 is clamped first.
  static VaultBackupSettings? _readVaultBackup(Object? value) {
    if (value is! Map) return null;
    final json = <String, Object?>{
      for (final f in value.entries)
        if (f.key is String) f.key as String: f.value,
    };
    final keep = json['keep'];
    if (keep is int) {
      json['keep'] = max(backupKeepMin, min(backupKeepMax, keep));
    }
    try {
      return VaultBackupSettings.fromJson(json);
    } on FormatException {
      return null;
    }
  }

  /// The one-time migration (R68, D14) of each `memex.vault_backups` path not
  /// in [done] (the paths with an entry under the new local key, `[]`
  /// included): an enabled entry with a destination becomes one desktop
  /// destination ([_migratedDestination]); a disabled, destination-less or
  /// malformed entry becomes `[]`.
  static Map<String, List<DesktopDestination>> _migrateVaultBackups(
    Object? stored,
    Set<String> done,
  ) {
    final decoded = _readOldVaultBackups(stored);
    if (decoded == null) return const {};
    final result = <String, List<DesktopDestination>>{};
    for (final e in decoded.entries) {
      final path = e.key;
      if (path is! String || done.contains(path)) continue;
      final old = _readVaultBackup(e.value);
      final destination = old?.destination;
      result[path] =
          (old == null ||
              !old.enabled ||
              destination == null ||
              destination.isEmpty)
          ? const <DesktopDestination>[]
          : List.unmodifiable([_migratedDestination(destination, old)]);
    }
    return result;
  }

  /// The desktop destination an enabled old entry becomes: its folder, kept
  /// as stored (the resolved path `backup-state.json` keys its history by),
  /// and its keep; every 24 hours when changed, or off when it was not
  /// automatic. A folder at a provider's `Open Memex Backups` path is that
  /// provider's cloud destination (D36, a string match only); any other is
  /// a chosen folder.
  static DesktopDestination _migratedDestination(
    String path,
    VaultBackupSettings old,
  ) {
    final cloud = _cloudFolderOf(path);
    return DesktopDestination(
      id: _mintDestinationId(),
      kind: cloud == null
          ? DesktopDestinationKind.folder
          : DesktopDestinationKind.cloud,
      provider: cloud?.provider,
      account: cloud?.account,
      path: path,
      schedule: old.automatic
          ? const BackupScheduleEveryHours(24)
          : const BackupScheduleOff(),
      onlyWhenChanged: true,
      keep: old.keep,
    );
  }

  /// The provider and account of the cloud folder at [path] (trailing
  /// slashes ignored), or null when it is no provider's backup folder.
  static ({BackupProvider provider, String? account})? _cloudFolderOf(
    String path,
  ) {
    var trimmed = path;
    while (trimmed.length > 1 && trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (_iCloudFolder.hasMatch(trimmed)) {
      return (provider: BackupProvider.icloud, account: null);
    }
    final google = _googleDriveFolder.firstMatch(trimmed);
    if (google != null) {
      return (provider: BackupProvider.googleDrive, account: google[1]);
    }
    final oneDrive = _oneDriveFolder.firstMatch(trimmed);
    if (oneDrive != null) {
      return (provider: BackupProvider.oneDrive, account: oneDrive[1]);
    }
    return null;
  }

  /// The [field] object of a stored desktop destination key, or null when
  /// the key is absent, not JSON, not format 1 or lacks the object.
  static Map<String, Object?>? _readStoredMap(Object? stored, String field) {
    if (stored is! String) return null;
    final decoded = _tryDecode(stored);
    if (decoded is! Map || decoded['format'] != _destinationsFormat) {
      return null;
    }
    final inner = decoded[field];
    return inner is Map<String, Object?> ? inner : null;
  }

  /// Each key's destination list. A value that is not a list reads as `[]`
  /// (still an entry); a destination that does not read is dropped.
  static Map<String, List<DesktopDestination>> _decodeDestinationLists(
    Map<String, Object?>? stored,
  ) => {
    for (final e in (stored ?? const <String, Object?>{}).entries)
      e.key: _decodeDestinationList(e.value),
  };

  static List<DesktopDestination> _decodeDestinationList(Object? value) {
    if (value is! List) return const <DesktopDestination>[];
    final result = <DesktopDestination>[];
    for (final d in value) {
      if (d is! Map<String, Object?>) continue;
      try {
        result.add(DesktopDestination.fromJson(d));
      } on FormatException {
        // Only this destination is dropped.
      }
    }
    return List.unmodifiable(result);
  }

  static Map<VaultRef, List<DesktopDestination>> _decodeHostedDestinations(
    Object? stored,
  ) {
    final result = <VaultRef, List<DesktopDestination>>{};
    final servers = _readStoredMap(stored, 'servers');
    for (final server in (servers ?? const <String, Object?>{}).entries) {
      final vaults = server.value;
      if (vaults is! Map<String, Object?>) continue;
      for (final v in _decodeDestinationLists(vaults).entries) {
        result[HostedVaultRef(server.key, v.key)] = v.value;
      }
    }
    return result;
  }

  static String _encodeLocalDestinations(
    Map<VaultRef, List<DesktopDestination>> all,
  ) => jsonEncode({
    'format': _destinationsFormat,
    'vaults': {
      for (final e in all.entries)
        if (e.key case LocalVaultRef(:final path))
          path: [for (final d in e.value) d.toJson()],
    },
  });

  static String _encodeHostedDestinations(
    Map<VaultRef, List<DesktopDestination>> all,
  ) {
    final servers = <String, Map<String, Object?>>{};
    for (final e in all.entries) {
      if (e.key case HostedVaultRef(:final serverId, :final vaultName)) {
        (servers[serverId] ??= {})[vaultName] = [
          for (final d in e.value) d.toJson(),
        ];
      }
    }
    return jsonEncode({'format': _destinationsFormat, 'servers': servers});
  }

  static Object? _tryDecode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

// The provider folders a migrated destination is matched against (D36): the
// `<provider folder>/Open Memex Backups` patterns the old
// single-destination backups used. The group is the account.
final _iCloudFolder = RegExp(
  r'/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups$',
);
final _googleDriveFolder = RegExp(
  r'/Library/CloudStorage/GoogleDrive-([^/]+)/My Drive/Open Memex Backups$',
);
final _oneDriveFolder = RegExp(
  r'/Library/CloudStorage/OneDrive-([^/]+)/Open Memex Backups$',
);

/// The effective spelling flags (Spec #392 req 19): grammar is checked only
/// while spelling is.
final spellCheckFlagsProvider = Provider<({bool spelling, bool grammar})>(
  (ref) => ref.watch(
    settingsProvider.select(
      (s) => (
        spelling: s.checkSpelling,
        grammar: s.checkSpelling && s.checkGrammar,
      ),
    ),
  ),
);

final settingsProvider = StateNotifierProvider<SettingsController, AppSettings>(
  (_) => throw UnimplementedError('overridden in main()'),
);
