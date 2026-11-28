// WI #321 (A0, D19, D22): per-vault backup settings. The providers'
// signatures are frozen. WI #323 (A2) fills the bodies over
// `AppSettings.vaultBackups`.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup_models.dart';
import 'settings.dart';
import 'vault_ref.dart';

/// The stored settings of the local vault at [path] (the path as opened), or
/// the defaults (`VaultBackupSettings()`) when none are stored.
final vaultBackupSettingsProvider =
    Provider.family<VaultBackupSettings, String>(
      (ref, path) =>
          ref.watch(settingsProvider.select((s) => s.vaultBackups[path])) ??
          const VaultBackupSettings(),
    );

/// Saves [settings] for the local vault at `vaultPath` (shared preferences,
/// then state). Read it with `ref.read(saveVaultBackupSettingsProvider)` from
/// a widget or a provider alike. It only stores: turning backups off or
/// changing the destination runs no CLI call and deletes no file.
final saveVaultBackupSettingsProvider =
    Provider<
      Future<void> Function(String vaultPath, VaultBackupSettings settings)
    >(
      (ref) =>
          (vaultPath, settings) => ref
              .read(settingsProvider.notifier)
              .setVaultBackup(vaultPath, settings),
    );

// ---------------------------------------------------------------------------
// WI #206 (A0, Spec #197 R68, ruling D13, D14): the desktop destination
// settings providers' signatures. A2 (#209) fills the bodies over
// `memex.local_vault_backups` and `memex.hosted_vault_backups`.
// ---------------------------------------------------------------------------

/// [vault]'s desktop destinations on this computer, in order (a local vault
/// keyed by its path, a hosted one by server id and vault name). Empty when
/// none are stored.
final desktopDestinationsProvider =
    Provider.family<List<DesktopDestination>, VaultRef>(
      (ref, vault) =>
          ref.watch(
            settingsProvider.select((s) => s.desktopDestinations[vault]),
          ) ??
          const <DesktopDestination>[],
    );

/// Every vault with desktop destinations stored under either key, open or
/// not (R19): what A4b's checks cover. A vault whose stored list is `[]` is
/// left out.
final allDesktopDestinationsProvider =
    Provider<Map<VaultRef, List<DesktopDestination>>>((ref) {
      final all = ref.watch(
        settingsProvider.select((s) => s.desktopDestinations),
      );
      return Map.unmodifiable({
        for (final e in all.entries)
          if (e.value.isNotEmpty) e.key: e.value,
      });
    });

/// Stores [destinations] as `vault`'s whole list. Completes false, storing
/// nothing, when the list breaks the limit (`canAddDesktopDestination`) or
/// holds the same place twice (`isDuplicateDestination`). It only stores:
/// removing a destination deletes no backup file (R7).
final saveDesktopDestinationsProvider =
    Provider<
      Future<bool> Function(VaultRef vault, List<DesktopDestination> list)
    >(
      (ref) =>
          (vault, list) => ref
              .read(settingsProvider.notifier)
              .setDesktopDestinations(vault, list),
    );
