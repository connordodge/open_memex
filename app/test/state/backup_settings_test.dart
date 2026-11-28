// WI #323 (A2, D22): per-vault backup settings. `AppSettings.vaultBackups`
// round-trips through `memex.vault_backups`, every existing setter and
// `copyWith` carry it forward, `setVaultBackup` touches one vault only, and
// `vaultBackupSettingsProvider` / `saveVaultBackupSettingsProvider` read and
// write it. Turning backups off or changing the destination runs no CLI and
// deletes nothing.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_settings_state.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_delete.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/state/vault_trash.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/backup_harness.dart';
import '../support/fake_vault_trash.dart';
import '../support/token_store_fakes.dart';

const _prefKey = 'memex.vault_backups';

// Paths with a space, `~` and `@` are the normal case.
const _vaultA = '/Users/test/My Vaults/alpha @home~1';
const _vaultB = '/Volumes/NAS share/bravo';
const _vaultC = '/Users/test/charlie';

/// Built from run-time values, so the constructor really runs.
VaultBackupSettings _settingsA() => VaultBackupSettings(
  enabled: true,
  destination: '/Volumes/NAS share/Open Memex Backups',
  keep: 45,
  automatic: false,
);

VaultBackupSettings _settingsB() => VaultBackupSettings(
  enabled: false,
  destination:
      '/Users/test/Library/Mobile Documents/com~apple~CloudDocs/'
      'Open Memex Backups',
  keep: 7,
);

VaultBackupSettings _settingsC() => VaultBackupSettings(
  enabled: true,
  destination: '/Volumes/Big Disk/Open Memex Backups',
  keep: 365,
);

Map<String, VaultBackupSettings> _seed() => {
  _vaultA: _settingsA(),
  _vaultB: _settingsB(),
};

String _seedJson() =>
    jsonEncode({for (final e in _seed().entries) e.key: e.value.toJson()});

Future<SettingsController> _load({Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({
    'memex.binary_path': 'fake-memex',
    ...prefs,
  });
  return loadSettingsKeepingPickedBinary(tokenStore: FakeTokenStore());
}

Future<Object?> _stored() async {
  final text = (await SharedPreferences.getInstance()).getString(_prefKey);
  return text == null ? null : jsonDecode(text);
}

/// A controller seeded with [_seed], for the guard tests.
Future<SettingsController> _seeded() => _load(prefs: {_prefKey: _seedJson()});

/// The seeded entries are still in state and in the preference.
Future<void> _expectSeedIntact(SettingsController c) async {
  expect(c.state.vaultBackups, _seed());
  expect(await _stored(), jsonDecode(_seedJson()));
}

void main() {
  group('AppSettings.vaultBackups', () {
    test('vaultBackups is an unmodifiable copy of the map it is given', () {
      final empty = AppSettings(memexBinaryPath: null);
      expect(empty.vaultBackups, isEmpty);
      expect(
        () => empty.vaultBackups[_vaultA] = _settingsA(),
        throwsUnsupportedError,
      );

      final source = {_vaultA: _settingsA()};
      final s = AppSettings(memexBinaryPath: null, vaultBackups: source);
      expect(s.vaultBackups, {_vaultA: _settingsA()});
      source[_vaultB] = _settingsB();
      expect(s.vaultBackups, {_vaultA: _settingsA()});
      expect(() => s.vaultBackups.remove(_vaultA), throwsUnsupportedError);
    });

    test('copyWith keeps vaultBackups when the field is not given', () {
      final s = AppSettings(
        memexBinaryPath: '/old/memex',
        recentVaults: const ['/a'],
        lastVault: '/a',
        savedServers: const [
          SavedServer(id: 'srv-1', name: 'Nas', url: 'http://nas'),
        ],
        vaultBackups: _seed(),
      );
      expect(s.copyWith().vaultBackups, _seed());
      expect(s.copyWith(memexBinaryPath: '/new/memex').vaultBackups, _seed());
      expect(s.copyWith(recentVaults: const ['/b']).vaultBackups, _seed());
      expect(s.copyWith(lastVault: '/b').vaultBackups, _seed());
      expect(s.copyWith(clearLastVault: true).vaultBackups, _seed());
      expect(
        s.copyWith(recentRefs: [LocalVaultRef('/c')]).vaultBackups,
        _seed(),
      );
      expect(
        s.copyWith(lastVaultRef: HostedVaultRef('srv-1', 'v')).vaultBackups,
        _seed(),
      );
      expect(s.copyWith(savedServers: const []).vaultBackups, _seed());
    });

    test('copyWith replaces vaultBackups when given, even an empty map', () {
      final s = AppSettings(memexBinaryPath: null, vaultBackups: _seed());
      expect(s.copyWith(vaultBackups: {_vaultC: _settingsC()}).vaultBackups, {
        _vaultC: _settingsC(),
      });
      expect(s.copyWith(vaultBackups: const {}).vaultBackups, isEmpty);
    });
  });

  group('memex.vault_backups preference', () {
    test('vaultBackups round-trips through memex.vault_backups', () async {
      final c = await _load();
      expect(c.state.vaultBackups, isEmpty);
      await c.setVaultBackup(_vaultA, _settingsA());
      await c.setVaultBackup(_vaultB, _settingsB());

      // The stored shape: a JSON object, vault path -> toJson.
      expect(await _stored(), {
        _vaultA: _settingsA().toJson(),
        _vaultB: _settingsB().toJson(),
      });

      // A fresh load (same stored prefs) reads the same values back.
      final reloaded = await loadSettingsKeepingPickedBinary(
        tokenStore: FakeTokenStore(),
      );
      expect(reloaded.state.vaultBackups, _seed());
    });

    test('an absent memex.vault_backups key loads as an empty map', () async {
      final c = await _load();
      expect(c.state.vaultBackups, isEmpty);
      expect(c.state.memexBinaryPath, 'fake-memex');
      // The empty map is not sticky: the first save is stored and reloads.
      await c.setVaultBackup(_vaultA, _settingsA());
      final reloaded = await loadSettingsKeepingPickedBinary(
        tokenStore: FakeTokenStore(),
      );
      expect(reloaded.state.vaultBackups, {_vaultA: _settingsA()});
    });

    test(
      'malformed JSON in memex.vault_backups loads as an empty map',
      () async {
        // Control: a well-formed value loads.
        final good = await _load(prefs: {_prefKey: _seedJson()});
        expect(good.state.vaultBackups, _seed());
        for (final bad in ['{not json', '', '[1, 2]', '"text"', 'null', '42']) {
          final c = await _load(prefs: {_prefKey: bad});
          expect(c.state.vaultBackups, isEmpty, reason: 'stored: $bad');
          // The rest of the settings still load.
          expect(c.state.memexBinaryPath, 'fake-memex', reason: 'stored: $bad');
        }
      },
    );

    test('a memex.vault_backups preference of the wrong type loads as an empty map', () async {
      // Control: a well-formed value loads.
      final good = await _load(prefs: {_prefKey: _seedJson()});
      expect(good.state.vaultBackups, _seed());
      final c = await _load(prefs: {_prefKey: 7});
      expect(c.state.vaultBackups, isEmpty);
      expect(c.state.memexBinaryPath, 'fake-memex');
    });

    test(
      'settings can be saved after a malformed memex.vault_backups load',
      () async {
        final c = await _load(prefs: {_prefKey: '{not json'});
        await c.setVaultBackup(_vaultA, _settingsA());
        expect(c.state.vaultBackups, {_vaultA: _settingsA()});
        expect(await _stored(), {_vaultA: _settingsA().toJson()});
      },
    );

    test(
      'a malformed entry drops only that vault and the others still load',
      () async {
        final text = jsonEncode({
          _vaultA: _settingsA().toJson(),
          '/not/a/map': 'text',
          '/wrong/enabled': {'enabled': 'yes'},
          '/wrong/destination': {'destination': 5},
          '/wrong/keep': {'keep': '30'},
          '/wrong/automatic': {'automatic': 1},
          _vaultB: _settingsB().toJson(),
        });
        final c = await _load(prefs: {_prefKey: text});
        expect(c.state.vaultBackups, _seed());
      },
    );

    test('an entry with missing keys takes the defaults', () async {
      final c = await _load(
        prefs: {
          _prefKey: jsonEncode({
            _vaultA: {'enabled': true},
            _vaultB: <String, Object?>{},
          }),
        },
      );
      expect(c.state.vaultBackups, {
        _vaultA: VaultBackupSettings(enabled: true),
        _vaultB: VaultBackupSettings(),
      });
    });

    test(
      'a stored keep outside 1 to 365 is clamped into range on read',
      () async {
        final text = jsonEncode({
          '/keep/zero': {'keep': 0},
          '/keep/negative': {'keep': -5},
          '/keep/low': {'keep': 1},
          '/keep/high': {'keep': 365},
          '/keep/over': {'keep': 366},
          '/keep/huge': {'keep': 999},
          '/keep/ok': {'keep': 45},
          _vaultA: _settingsA().toJson(),
        });
        final c = await _load(prefs: {_prefKey: text});
        final keeps = {
          for (final e in c.state.vaultBackups.entries) e.key: e.value.keep,
        };
        expect(keeps, {
          '/keep/zero': 1,
          '/keep/negative': 1,
          '/keep/low': 1,
          '/keep/high': 365,
          '/keep/over': 365,
          '/keep/huge': 365,
          '/keep/ok': 45,
          _vaultA: 45,
        });
        // The other fields of a clamped entry load as stored.
        expect(c.state.vaultBackups[_vaultA], _settingsA());
      },
    );
  });

  group('SettingsController.setVaultBackup', () {
    test('setVaultBackup saves for that vault path only', () async {
      final c = await _seeded();
      await c.setVaultBackup(_vaultA, _settingsC());
      expect(c.state.vaultBackups, {
        _vaultA: _settingsC(),
        _vaultB: _settingsB(),
      });
      expect(await _stored(), {
        _vaultA: _settingsC().toJson(),
        _vaultB: _settingsB().toJson(),
      });
    });

    test('setVaultBackup adds a new vault and keeps the others', () async {
      final c = await _seeded();
      await c.setVaultBackup(_vaultC, _settingsC());
      expect(c.state.vaultBackups, {..._seed(), _vaultC: _settingsC()});
      expect(await _stored(), {
        for (final e in {..._seed(), _vaultC: _settingsC()}.entries)
          e.key: e.value.toJson(),
      });
    });

    test(
      'setVaultBackup changes nothing outside memex.vault_backups',
      () async {
        final c = await _seeded();
        await c.rememberVault('/some/vault');
        final prefs = await SharedPreferences.getInstance();
        final recentsBefore = prefs.getStringList('memex.recent_refs');
        final lastBefore = prefs.getString('memex.last_vault_ref');
        await c.setVaultBackup(_vaultA, _settingsC());
        expect(c.state.vaultBackups[_vaultA], _settingsC());
        expect(c.state.recentVaults, ['/some/vault']);
        expect(c.state.lastVault, '/some/vault');
        expect(c.state.memexBinaryPath, 'fake-memex');
        expect(prefs.getStringList('memex.recent_refs'), recentsBefore);
        expect(prefs.getString('memex.last_vault_ref'), lastBefore);
      },
    );
  });

  group('SettingsController.removeVaultBackup (WI #348)', () {
    test('removeVaultBackup removes only that vault entry', () async {
      final c = await _seeded();
      await c.removeVaultBackup(_vaultA);
      expect(c.state.vaultBackups, {_vaultB: _settingsB()});
      expect(await _stored(), {_vaultB: _settingsB().toJson()});
      // A fresh load reads the same.
      final reloaded = await loadSettingsKeepingPickedBinary(
        tokenStore: FakeTokenStore(),
      );
      expect(reloaded.state.vaultBackups, {_vaultB: _settingsB()});
    });

    test('removeVaultBackup of every entry leaves an empty map', () async {
      final c = await _seeded();
      await c.removeVaultBackup(_vaultA);
      await c.removeVaultBackup(_vaultB);
      expect(c.state.vaultBackups, isEmpty);
      final reloaded = await loadSettingsKeepingPickedBinary(
        tokenStore: FakeTokenStore(),
      );
      expect(reloaded.state.vaultBackups, isEmpty);
    });

    test('removeVaultBackup of a path with no entry changes nothing', () async {
      final c = await _seeded();
      await c.removeVaultBackup(_vaultC);
      await _expectSeedIntact(c);
      // Control: the same call on a present path does remove it.
      await c.removeVaultBackup(_vaultB);
      expect(c.state.vaultBackups, {_vaultA: _settingsA()});
    });

    test(
      'removeVaultBackup changes nothing outside memex.vault_backups',
      () async {
        final c = await _seeded();
        await c.rememberVault('/some/vault');
        final prefs = await SharedPreferences.getInstance();
        final recentsBefore = prefs.getStringList('memex.recent_refs');
        final lastBefore = prefs.getString('memex.last_vault_ref');
        await c.removeVaultBackup(_vaultA);
        expect(c.state.vaultBackups.containsKey(_vaultA), isFalse);
        expect(c.state.recentVaults, ['/some/vault']);
        expect(c.state.lastVault, '/some/vault');
        expect(c.state.memexBinaryPath, 'fake-memex');
        expect(prefs.getStringList('memex.recent_refs'), recentsBefore);
        expect(prefs.getString('memex.last_vault_ref'), lastBefore);
      },
    );
  });

  group('existing setters keep vaultBackups intact', () {
    test('setMemexBinary keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.setMemexBinary('/opt/memex');
      expect(c.state.memexBinaryPath, '/opt/memex');
      await _expectSeedIntact(c);
      await c.setMemexBinary(null);
      await _expectSeedIntact(c);
    });

    test('rememberVault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberVault('/new/vault');
      expect(c.state.recentVaults, ['/new/vault']);
      await _expectSeedIntact(c);
    });

    test('rememberRef of a hosted vault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberRef(HostedVaultRef('srv-1', 'team'));
      expect(c.state.lastVaultRef, HostedVaultRef('srv-1', 'team'));
      await _expectSeedIntact(c);
    });

    test('forgetVault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberVault('/new/vault');
      await c.forgetVault('/new/vault');
      expect(c.state.recentVaults, isEmpty);
      await _expectSeedIntact(c);
    });

    test('forgetRef of the last vault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberRef(LocalVaultRef('/new/vault'));
      await c.forgetRef(LocalVaultRef('/new/vault'));
      expect(c.state.lastVaultRef, isNull);
      await _expectSeedIntact(c);
    });

    test('forgetRef of another vault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberRef(LocalVaultRef('/keep/me'));
      await c.rememberRef(LocalVaultRef('/new/vault'));
      await c.forgetRef(LocalVaultRef('/keep/me'));
      expect(c.state.lastVaultRef, LocalVaultRef('/new/vault'));
      await _expectSeedIntact(c);
    });

    test('clearLastVault keeps vaultBackups intact', () async {
      final c = await _seeded();
      await c.rememberVault('/new/vault');
      await c.clearLastVault();
      expect(c.state.lastVaultRef, isNull);
      await _expectSeedIntact(c);
    });

    test('saveServer keeps vaultBackups intact', () async {
      final c = await _seeded();
      final server = await c.saveServer(
        name: 'Nas',
        url: 'http://nas.local:8080',
        token: 'tok',
      );
      expect(c.state.savedServers.single, same(server));
      await _expectSeedIntact(c);
      // Saving the same URL again goes through the update path.
      await c.saveServer(
        name: 'Nas 2',
        url: 'http://nas.local:8080',
        token: 't',
      );
      await _expectSeedIntact(c);
    });

    test('updateServer keeps vaultBackups intact', () async {
      final c = await _seeded();
      final server = await c.saveServer(
        name: 'Nas',
        url: 'http://nas.local:8080',
        token: 'tok',
      );
      await c.updateServer(server.id, name: 'Renamed', url: 'http://nas2');
      expect(c.state.savedServers.single.name, 'Renamed');
      await _expectSeedIntact(c);
    });

    test('removeServer keeps vaultBackups intact', () async {
      final c = await _seeded();
      final server = await c.saveServer(
        name: 'Nas',
        url: 'http://nas.local:8080',
        token: 'tok',
      );
      await c.rememberRef(HostedVaultRef(server.id, 'team'));
      await c.removeServer(server.id);
      expect(c.state.savedServers, isEmpty);
      expect(c.state.lastVaultRef, isNull);
      await _expectSeedIntact(c);
    });
  });

  group('vaultBackupSettingsProvider', () {
    test('vaultBackupSettingsProvider returns the defaults for a vault with no entry', () async {
      final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
      final s = h.read(vaultBackupSettingsProvider(_vaultC));
      expect(s.enabled, isFalse);
      expect(s.destination, isNull);
      expect(s.keep, 30);
      expect(s.automatic, isTrue);
      expect(s, VaultBackupSettings());
      // A vault with an entry reads it, so the defaults are not a stub.
      expect(h.read(vaultBackupSettingsProvider(_vaultA)), _settingsA());
    });

    test(
      'vaultBackupSettingsProvider returns the stored settings of that vault',
      () async {
        final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
        expect(h.read(vaultBackupSettingsProvider(_vaultA)), _settingsA());
        expect(h.read(vaultBackupSettingsProvider(_vaultB)), _settingsB());
      },
    );

    test(
      'vaultBackupSettingsProvider returns the saved value after a save',
      () async {
        final h = await createBackupContainer();
        final seen = <VaultBackupSettings>[];
        h.container.listen(
          vaultBackupSettingsProvider(_vaultA),
          (_, next) => seen.add(next),
        );
        expect(
          h.read(vaultBackupSettingsProvider(_vaultA)),
          VaultBackupSettings(),
        );

        await h.read(saveVaultBackupSettingsProvider)(_vaultA, _settingsA());

        expect(h.read(vaultBackupSettingsProvider(_vaultA)), _settingsA());
        expect(seen, [_settingsA()]);
        // Another vault still reads the defaults.
        expect(
          h.read(vaultBackupSettingsProvider(_vaultB)),
          VaultBackupSettings(),
        );
        // The save reached the preference and the settings state.
        expect(await _stored(), {_vaultA: _settingsA().toJson()});
        expect(h.read(settingsProvider).vaultBackups, {_vaultA: _settingsA()});
      },
    );

    test('vaultBackupSettingsProvider of a vault is not rebuilt by a save for another vault', () async {
      final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
      final seenA = <VaultBackupSettings>[];
      final seenC = <VaultBackupSettings>[];
      h.container.listen(
        vaultBackupSettingsProvider(_vaultA),
        (_, next) => seenA.add(next),
      );
      h.container.listen(
        vaultBackupSettingsProvider(_vaultC),
        (_, next) => seenC.add(next),
      );
      // An unrelated setting changes: no vault is notified.
      await h.read(settingsProvider.notifier).setMemexBinary('other-memex');
      await pumpEventQueue();
      expect(seenA, isEmpty);
      expect(seenC, isEmpty);

      await h.read(saveVaultBackupSettingsProvider)(_vaultC, _settingsC());
      await pumpEventQueue();

      expect(seenC, [_settingsC()]);
      expect(seenA, isEmpty);
    });

    test('saving one vault leaves another vault settings unchanged', () async {
      final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
      await h.read(saveVaultBackupSettingsProvider)(_vaultC, _settingsC());
      expect(h.read(vaultBackupSettingsProvider(_vaultA)), _settingsA());
      expect(h.read(vaultBackupSettingsProvider(_vaultB)), _settingsB());
      expect(h.read(vaultBackupSettingsProvider(_vaultC)), _settingsC());
    });

    test(
      'the save function works from a provider as well as a widget',
      () async {
        final viaProvider = Provider<Future<void>>(
          (ref) =>
              ref.read(saveVaultBackupSettingsProvider)(_vaultA, _settingsA()),
        );
        final h = await createBackupContainer();
        await h.read(viaProvider);
        expect(h.read(vaultBackupSettingsProvider(_vaultA)), _settingsA());
      },
    );
  });

  group('turning off and changing the destination', () {
    const oldDestination = '/Volumes/NAS share/Open Memex Backups';
    const newDestination = '/Volumes/Big Disk/Open Memex Backups';

    test(
      'turning backups off saves settings and runs no CLI call or delete',
      () async {
        final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
        final backupFile = '$oldDestination/Alpha-20261109T090000Z.memex.zip';
        h.probe.addFile(backupFile);
        final callsBefore = List.of(h.probe.calls);

        final on = h.read(vaultBackupSettingsProvider(_vaultA));
        expect(on.enabled, isTrue);
        await h.read(saveVaultBackupSettingsProvider)(
          _vaultA,
          on.copyWith(enabled: false),
        );

        final off = h.read(vaultBackupSettingsProvider(_vaultA));
        expect(off.enabled, isFalse);
        // The destination, keep and automatic stay stored.
        expect(off.destination, oldDestination);
        expect(off.keep, 45);
        expect(off.automatic, isFalse);
        expect(await _stored(), containsPair(_vaultA, off.toJson()));

        expect(h.cli.calls, isEmpty);
        expect(h.runner.calls, isEmpty);
        expect(h.probe.calls, callsBefore);
        expect(await h.probe.listNames(oldDestination), [
          'Alpha-20261109T090000Z.memex.zip',
        ]);
      },
    );

    test(
      'changing the destination saves settings and runs no CLI call or delete',
      () async {
        final h = await createBackupContainer(prefs: {_prefKey: _seedJson()});
        h.probe.addFile('$oldDestination/Alpha-20261109T090000Z.memex.zip');
        h.probe.addDirectory(newDestination);
        final callsBefore = List.of(h.probe.calls);

        final before = h.read(vaultBackupSettingsProvider(_vaultA));
        await h.read(saveVaultBackupSettingsProvider)(
          _vaultA,
          before.copyWith(destination: newDestination),
        );

        final after = h.read(vaultBackupSettingsProvider(_vaultA));
        expect(after.destination, newDestination);
        expect(after.enabled, before.enabled);
        expect(after.keep, before.keep);
        expect(after.automatic, before.automatic);

        expect(h.cli.calls, isEmpty);
        expect(h.runner.calls, isEmpty);
        expect(h.probe.calls, callsBefore);
        // The old destination keeps its backups.
        expect(await h.probe.listNames(oldDestination), [
          'Alpha-20261109T090000Z.memex.zip',
        ]);
      },
    );
  });
  _wi209DesktopDestinationTests();
}

// ---------------------------------------------------------------------------
// WI #209 (A2, Spec #197 R5, R27, R68; rulings D14, P8, P9): desktop
// destinations under `memex.local_vault_backups` and
// `memex.hosted_vault_backups`, saved through A0's predicates, dropped with a
// deleted vault or a removed server (and that server's agent-token entry).
// ---------------------------------------------------------------------------

const _wi209LocalKey = 'memex.local_vault_backups';
const _wi209HostedKey = 'memex.hosted_vault_backups';
const _wi209ServersKey = 'memex.vault_servers';

const _wi209Local = '/vaults/My Vault';
const _wi209OtherLocal = '/vaults/bravo @home~1';

/// A folder destination built from run-time values.
DesktopDestination _wi209Dest(int i, {String? path, String? id}) =>
    DesktopDestination(
      id: id ?? 'dest-$i-${'x' * (i % 3)}',
      kind: DesktopDestinationKind.folder,
      path: path ?? '/backups/disk $i/Open Memex Backups',
      schedule: BackupScheduleDaily(BackupWallTime(3, i % 60)),
      onlyWhenChanged: i.isEven,
      keep: 10 + i,
    );

/// A cloud destination built from run-time values.
DesktopDestination _wi209Cloud(int i, {required String path}) =>
    DesktopDestination(
      id: 'cloud-$i',
      kind: DesktopDestinationKind.cloud,
      provider: BackupProvider.googleDrive,
      account: 'person$i@example.com',
      path: path,
      schedule: BackupScheduleEveryHours(backupScheduleEveryHours[i % 8]),
      onlyWhenChanged: true,
      keep: 30 + i,
    );

List<String> _wi209ServersPref(List<SavedServer> servers) => [
  for (final s in servers)
    jsonEncode({'id': s.id, 'name': s.name, 'url': s.url}),
];

/// A token store whose delete of [failOn] records the call and throws.
class _Wi209FailingDeleteStore extends FakeTokenStore {
  _Wi209FailingDeleteStore(super.initial, {required this.failOn});

  final String failOn;

  @override
  Future<void> delete(String serverId) async {
    await super.delete(serverId);
    if (serverId == failOn) throw StateError('keychain refused');
  }
}

class _Wi209Rig {
  _Wi209Rig(this.settings, this.tokens, this.container);

  final SettingsController settings;
  final FakeTokenStore tokens;
  final ProviderContainer container;

  static Future<_Wi209Rig> load({
    Map<String, Object> prefs = const {},
    Map<String, String>? tokens,
    List<Override> overrides = const [],
  }) async {
    SharedPreferences.setMockInitialValues({
      'memex.binary_path': 'fake-memex',
      ...prefs,
    });
    final store = FakeTokenStore(tokens);
    final settings = await loadSettingsKeepingPickedBinary(tokenStore: store);
    final container = ProviderContainer(
      overrides: [settingsProvider.overrideWith((_) => settings), ...overrides],
    );
    addTearDown(container.dispose);
    return _Wi209Rig(settings, store, container);
  }

  List<DesktopDestination> of(VaultRef vault) =>
      container.read(desktopDestinationsProvider(vault));

  Future<bool> save(VaultRef vault, List<DesktopDestination> list) =>
      container.read(saveDesktopDestinationsProvider)(vault, list);

  int count(String call) => tokens.calls.where((c) => c == call).length;
}

/// A container over a relaunched settings controller (only prefs survive).
Future<ProviderContainer> _wi209Relaunch() async {
  final relaunched = await relaunchSettings(tokenStore: FakeTokenStore());
  final container = ProviderContainer(
    overrides: [settingsProvider.overrideWith((_) => relaunched)],
  );
  addTearDown(container.dispose);
  return container;
}

Future<String?> _wi209Raw(String key) async =>
    (await SharedPreferences.getInstance()).getString(key);

Future<Object?> _wi209Json(String key) async {
  final text = await _wi209Raw(key);
  return text == null ? null : jsonDecode(text);
}

/// [d]'s stored JSON as it reads back from prefs.
Object? _wi209Wire(DesktopDestination d) => jsonDecode(jsonEncode(d.toJson()));

String _wi209LocalValue(Map<String, List<DesktopDestination>> vaults) =>
    jsonEncode({
      'format': 1,
      'vaults': {
        for (final e in vaults.entries)
          e.key: [for (final d in e.value) d.toJson()],
      },
    });

String _wi209HostedValue(
  Map<String, Map<String, List<DesktopDestination>>> servers,
) => jsonEncode({
  'format': 1,
  'servers': {
    for (final s in servers.entries)
      s.key: {
        for (final v in s.value.entries)
          v.key: [for (final d in v.value) d.toJson()],
      },
  },
});

/// Makes [dir] a vault folder `VaultDb.isVault` accepts.
Future<void> _wi209MakeVault(String dir) async {
  await Directory(dir).create(recursive: true);
  await File(p.join(dir, 'manifest.json')).writeAsString('{"v":1}');
  await File(p.join(dir, 'memex.db')).writeAsString('db');
}

void _wi209DesktopDestinationTests() {
  group('saving desktop destinations: limit and duplicates (AC5)', () {
    test('saving 8 desktop destinations is accepted and stored', () async {
      final rig = await _Wi209Rig.load();
      final eight = [
        for (var i = 0; i < maxDestinationsPerKind; i++) _wi209Dest(i),
      ];
      expect(await rig.save(const LocalVaultRef(_wi209Local), eight), isTrue);
      expect(rig.of(const LocalVaultRef(_wi209Local)), eight);
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          _wi209Local: [for (final d in eight) _wi209Wire(d)],
        },
      });
    });

    test(
      'saving a 9th desktop destination is refused and nothing is written',
      () async {
        final rig = await _Wi209Rig.load();
        const vault = LocalVaultRef(_wi209Local);
        final eight = [
          for (var i = 0; i < maxDestinationsPerKind; i++) _wi209Dest(i),
        ];
        expect(await rig.save(vault, eight), isTrue);
        final before = await _wi209Raw(_wi209LocalKey);
        expect(before, isNotNull);

        expect(await rig.save(vault, [...eight, _wi209Dest(8)]), isFalse);
        expect(await _wi209Raw(_wi209LocalKey), before);
        expect(rig.of(vault), eight);

        // Nothing reached the stored value either: a relaunch reads eight.
        final container = await _wi209Relaunch();
        expect(container.read(desktopDestinationsProvider(vault)), eight);
      },
    );

    test('saving a 9th hosted desktop destination is refused and nothing is written', () async {
      final rig = await _Wi209Rig.load();
      const vault = HostedVaultRef('srv-a', 'My Vault');
      final eight = [
        for (var i = 0; i < maxDestinationsPerKind; i++) _wi209Dest(i),
      ];
      expect(await rig.save(vault, eight), isTrue);
      final before = await _wi209Raw(_wi209HostedKey);
      expect(before, isNotNull);
      expect(await rig.save(vault, [...eight, _wi209Dest(9)]), isFalse);
      expect(await _wi209Raw(_wi209HostedKey), before);
      expect(rig.of(vault), eight);
    });

    test(
      'saving the same folder twice is refused and nothing is written',
      () async {
        final rig = await _Wi209Rig.load();
        const vault = LocalVaultRef(_wi209Local);
        final first = _wi209Dest(1);
        expect(await rig.save(vault, [first]), isTrue);
        final before = await _wi209Raw(_wi209LocalKey);
        expect(before, isNotNull);

        // The same resolved path under another id, once with a trailing
        // slash (A0's predicate ignores it), and a cloud folder at that path.
        for (final dup in [
          _wi209Dest(2, path: first.path),
          _wi209Dest(3, path: '${first.path}/'),
          _wi209Cloud(4, path: first.path),
        ]) {
          expect(await rig.save(vault, [first, dup]), isFalse, reason: '$dup');
          expect(await _wi209Raw(_wi209LocalKey), before, reason: '$dup');
          expect(rig.of(vault), [first], reason: '$dup');
        }
      },
    );

    test(
      'a duplicate anywhere in a longer list is refused and nothing is written',
      () async {
        final rig = await _Wi209Rig.load();
        const vault = LocalVaultRef(_wi209Local);
        final first = _wi209Dest(1);
        expect(await rig.save(vault, [first]), isTrue);
        final before = await _wi209Raw(_wi209LocalKey);
        expect(before, isNotNull);

        // The repeat is neither the last item nor next to its twin only: a
        // check of the last item alone, or of neighbours alone, accepts one
        // of these.
        final lists = {
          'middle': [first, _wi209Dest(2, path: first.path), _wi209Dest(3)],
          'last, not adjacent': [
            first,
            _wi209Dest(3),
            _wi209Dest(2, path: first.path),
          ],
          'first two of three, trailing slash': [
            first,
            _wi209Dest(2, path: '${first.path}/'),
            _wi209Dest(4),
          ],
        };
        for (final e in lists.entries) {
          expect(await rig.save(vault, e.value), isFalse, reason: e.key);
          expect(await _wi209Raw(_wi209LocalKey), before, reason: e.key);
          expect(rig.of(vault), [first], reason: e.key);
        }
      },
    );

    test('a refused duplicate on a new vault stores no entry for it', () async {
      final rig = await _Wi209Rig.load();
      const vault = LocalVaultRef(_wi209Local);
      final a = _wi209Dest(1);
      expect(await rig.save(vault, [a, _wi209Dest(2, path: a.path)]), isFalse);
      expect(rig.of(vault), isEmpty);
      final stored = await _wi209Json(_wi209LocalKey);
      if (stored is Map) {
        expect(stored['vaults'], isNot(contains(_wi209Local)));
      }
      // A valid list for the vault is accepted afterwards.
      expect(await rig.save(vault, [a]), isTrue);
      expect(rig.of(vault), [a]);
    });

    test('the same folder in two vaults saves for both', () async {
      final rig = await _Wi209Rig.load();
      final shared = '/backups/shared ${_wi209Local.length}';
      final a = _wi209Dest(1, path: shared);
      final b = _wi209Dest(2, path: shared);
      final h = _wi209Dest(3, path: shared);
      expect(await rig.save(const LocalVaultRef(_wi209Local), [a]), isTrue);
      expect(
        await rig.save(const LocalVaultRef(_wi209OtherLocal), [b]),
        isTrue,
      );
      expect(await rig.save(const HostedVaultRef('srv-a', 'v'), [h]), isTrue);
      expect(rig.of(const LocalVaultRef(_wi209Local)), [a]);
      expect(rig.of(const LocalVaultRef(_wi209OtherLocal)), [b]);
      expect(rig.of(const HostedVaultRef('srv-a', 'v')), [h]);
    });
  });

  group('desktop destination writes that overlap (review r1 #1)', () {
    test('two unawaited saves for different local vaults both stay', () async {
      final rig = await _Wi209Rig.load();
      const a = LocalVaultRef(_wi209Local);
      const b = LocalVaultRef(_wi209OtherLocal);
      final da = _wi209Dest(1);
      final db = _wi209Dest(2);
      final fa = rig.save(a, [da]);
      final fb = rig.save(b, [db]);
      expect(await Future.wait([fa, fb]), [true, true]);
      expect(rig.of(a), [da]);
      expect(rig.of(b), [db]);
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          _wi209Local: [_wi209Wire(da)],
          _wi209OtherLocal: [_wi209Wire(db)],
        },
      });
      final container = await _wi209Relaunch();
      expect(container.read(desktopDestinationsProvider(a)), [da]);
      expect(container.read(desktopDestinationsProvider(b)), [db]);
    });

    test(
      'an unawaited save and remove for different vaults both apply',
      () async {
        final da = _wi209Dest(1);
        final db = _wi209Dest(2);
        final rig = await _Wi209Rig.load(
          prefs: {
            _wi209LocalKey: _wi209LocalValue({
              _wi209Local: [da],
            }),
          },
        );
        const a = LocalVaultRef(_wi209Local);
        const b = LocalVaultRef(_wi209OtherLocal);
        final fb = rig.save(b, [db]);
        final fa = rig.settings.removeDesktopDestinations(a);
        await Future.wait([fb, fa]);
        expect(rig.of(a), isEmpty);
        expect(rig.of(b), [db]);
        expect(await _wi209Json(_wi209LocalKey), {
          'format': 1,
          'vaults': {
            _wi209OtherLocal: [_wi209Wire(db)],
          },
        });
      },
    );

    test('an unawaited local save and hosted save both stay, and a later local save keeps the first', () async {
      final rig = await _Wi209Rig.load();
      const local = LocalVaultRef(_wi209Local);
      const hosted = HostedVaultRef('srv-a', 'My Vault');
      const other = LocalVaultRef(_wi209OtherLocal);
      final dl = _wi209Dest(1);
      final dh = _wi209Dest(2);
      final fl = rig.save(local, [dl]);
      final fh = rig.save(hosted, [dh]);
      expect(await Future.wait([fl, fh]), [true, true]);
      expect(rig.of(local), [dl]);
      expect(rig.of(hosted), [dh]);

      // A later local save must not wipe the first one from disk.
      final d3 = _wi209Dest(3);
      expect(await rig.save(other, [d3]), isTrue);
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          _wi209Local: [_wi209Wire(dl)],
          _wi209OtherLocal: [_wi209Wire(d3)],
        },
      });
      expect(await _wi209Json(_wi209HostedKey), {
        'format': 1,
        'servers': {
          'srv-a': {
            'My Vault': [_wi209Wire(dh)],
          },
        },
      });
    });

    test('two unawaited saves for one vault end on the second list', () async {
      final rig = await _Wi209Rig.load();
      const vault = LocalVaultRef(_wi209Local);
      final first = [_wi209Dest(1)];
      final second = [_wi209Dest(2), _wi209Dest(3)];
      final f1 = rig.save(vault, first);
      final f2 = rig.save(vault, second);
      await Future.wait([f1, f2]);
      expect(rig.of(vault), second);
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          _wi209Local: [for (final d in second) _wi209Wire(d)],
        },
      });
    });
  });

  group('hosted desktop destinations (AC6)', () {
    test('hosted destinations save under servers, serverId and vaultName apart from local ones', () async {
      final rig = await _Wi209Rig.load();
      final local = _wi209Dest(1);
      final a1 = _wi209Dest(2);
      final a2 = _wi209Cloud(
        3,
        path: '/cloud/drive ${3 * 3}/Open Memex Backups',
      );
      final b1 = _wi209Dest(4);

      expect(await rig.save(const LocalVaultRef(_wi209Local), [local]), isTrue);
      expect(
        await rig.save(const HostedVaultRef('srv-a', 'My Vault'), [a1]),
        isTrue,
      );
      expect(
        await rig.save(const HostedVaultRef('srv-a', 'team notes'), [a2]),
        isTrue,
      );
      expect(
        await rig.save(const HostedVaultRef('srv-b', 'My Vault'), [b1]),
        isTrue,
      );

      expect(await _wi209Json(_wi209HostedKey), {
        'format': 1,
        'servers': {
          'srv-a': {
            'My Vault': [_wi209Wire(a1)],
            'team notes': [_wi209Wire(a2)],
          },
          'srv-b': {
            'My Vault': [_wi209Wire(b1)],
          },
        },
      });
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          _wi209Local: [_wi209Wire(local)],
        },
      });

      expect(rig.of(const LocalVaultRef(_wi209Local)), [local]);
      expect(rig.of(const HostedVaultRef('srv-a', 'My Vault')), [a1]);
      expect(rig.of(const HostedVaultRef('srv-a', 'team notes')), [a2]);
      expect(rig.of(const HostedVaultRef('srv-b', 'My Vault')), [b1]);
      // A local vault whose path is a hosted vault's name is not it.
      expect(rig.of(const LocalVaultRef('My Vault')), isEmpty);
      expect(rig.of(const HostedVaultRef('srv-c', 'My Vault')), isEmpty);
    });

    test('hosted destinations load back from the hosted key', () async {
      final a1 = _wi209Dest(5);
      final b1 = _wi209Cloud(6, path: '/cloud/one ${6 * 2}/Open Memex Backups');
      final b2 = _wi209Dest(8);
      final local = _wi209Dest(7);
      final rig = await _Wi209Rig.load(
        prefs: {
          _wi209HostedKey: _wi209HostedValue({
            'srv-a': {
              'My Vault': [a1],
            },
            'srv-b': {
              'My Vault': [b1, b2],
            },
          }),
          _wi209LocalKey: _wi209LocalValue({
            _wi209Local: [local],
          }),
        },
      );
      expect(rig.of(const HostedVaultRef('srv-a', 'My Vault')), [a1]);
      expect(rig.of(const HostedVaultRef('srv-b', 'My Vault')), [b1, b2]);
      expect(rig.of(const LocalVaultRef(_wi209Local)), [local]);

      final all = rig.container.read(allDesktopDestinationsProvider);
      expect(
        all,
        containsPair(const HostedVaultRef('srv-a', 'My Vault'), [a1]),
      );
      expect(
        all,
        containsPair(const HostedVaultRef('srv-b', 'My Vault'), [b1, b2]),
      );
      expect(all, containsPair(const LocalVaultRef(_wi209Local), [local]));
    });

    test('saved hosted destinations survive a relaunch', () async {
      final rig = await _Wi209Rig.load();
      const vault = HostedVaultRef('srv-a', 'My Vault');
      final list = [_wi209Dest(1), _wi209Cloud(2, path: '/cloud/x ${2 * 5}')];
      expect(await rig.save(vault, list), isTrue);
      final container = await _wi209Relaunch();
      expect(container.read(desktopDestinationsProvider(vault)), list);
    });

    test('saving one hosted vault keeps the other vaults entries', () async {
      final keptLocal = _wi209Dest(1);
      final keptHosted = _wi209Dest(2);
      final local = _wi209LocalValue({
        _wi209Local: [keptLocal],
      });
      final rig = await _Wi209Rig.load(
        prefs: {
          _wi209LocalKey: local,
          _wi209HostedKey: _wi209HostedValue({
            'srv-a': {
              'other': [keptHosted],
            },
          }),
        },
      );
      final fresh = _wi209Dest(3);
      expect(
        await rig.save(const HostedVaultRef('srv-a', 'My Vault'), [fresh]),
        isTrue,
      );
      expect(rig.of(const HostedVaultRef('srv-a', 'other')), [keptHosted]);
      expect(rig.of(const LocalVaultRef(_wi209Local)), [keptLocal]);
      expect(rig.of(const HostedVaultRef('srv-a', 'My Vault')), [fresh]);
      expect(await _wi209Json(_wi209HostedKey), {
        'format': 1,
        'servers': {
          'srv-a': {
            'other': [_wi209Wire(keptHosted)],
            'My Vault': [_wi209Wire(fresh)],
          },
        },
      });
      expect(await _wi209Json(_wi209LocalKey), jsonDecode(local));
    });
  });

  group('deleting a vault (AC7)', () {
    test('deleting a vault removes its entries under both keys', () async {
      final root = await Directory.systemTemp.createTemp('memex_209_del_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final vault = p.join(root.path, 'My Vault');
      final other = p.join(root.path, 'Other Vault');
      await _wi209MakeVault(vault);
      await _wi209MakeVault(other);
      final mine = _wi209Dest(1);
      final theirs = _wi209Dest(2);
      final hosted = _wi209Dest(3);
      final trash = FakeVaultTrash();
      final rig = await _Wi209Rig.load(
        prefs: {
          _prefKey: jsonEncode({
            vault: VaultBackupSettings(
              enabled: true,
              destination: mine.path,
              keep: 12,
            ).toJson(),
            other: VaultBackupSettings(
              enabled: true,
              destination: theirs.path,
              keep: 4,
            ).toJson(),
          }),
          _wi209LocalKey: _wi209LocalValue({
            vault: [mine],
            other: [theirs],
          }),
          _wi209HostedKey: _wi209HostedValue({
            'srv-a': {
              'My Vault': [hosted],
            },
          }),
        },
        overrides: [vaultTrashProvider.overrideWithValue(trash)],
      );

      final result = await rig.container
          .read(vaultDeleterProvider)
          .delete(vault);
      expect(result, isA<VaultDeleted>());
      expect(trash.calls, [vault]);

      // The new key drops the vault and keeps the other one.
      expect(await _wi209Json(_wi209LocalKey), {
        'format': 1,
        'vaults': {
          other: [_wi209Wire(theirs)],
        },
      });
      // The old key drops it too, so no later load migrates it back.
      final old = await _wi209Json(_prefKey);
      expect(old, isA<Map<String, Object?>>());
      final oldMap = old! as Map<String, Object?>;
      expect(oldMap.containsKey(vault), isFalse);
      expect(oldMap.containsKey(other), isTrue);
      expect(rig.of(LocalVaultRef(vault)), isEmpty);
      expect(rig.of(LocalVaultRef(other)), [theirs]);
      // A hosted vault of the same name is not this vault.
      expect(rig.of(const HostedVaultRef('srv-a', 'My Vault')), [hosted]);

      final container = await _wi209Relaunch();
      expect(
        container.read(desktopDestinationsProvider(LocalVaultRef(vault))),
        isEmpty,
      );
      expect(
        container.read(desktopDestinationsProvider(LocalVaultRef(other))),
        [theirs],
      );
    });

    test(
      'a failed vault delete leaves the desktop destinations alone',
      () async {
        final root = await Directory.systemTemp.createTemp('memex_209_fail_');
        addTearDown(() async {
          if (await root.exists()) await root.delete(recursive: true);
        });
        final vault = p.join(root.path, 'My Vault');
        await _wi209MakeVault(vault);
        final mine = _wi209Dest(1);
        final trash = FakeVaultTrash()..answer(const TrashPermission());
        final local = _wi209LocalValue({
          vault: [mine],
        });
        final rig = await _Wi209Rig.load(
          prefs: {_wi209LocalKey: local},
          overrides: [vaultTrashProvider.overrideWithValue(trash)],
        );
        expect(rig.of(LocalVaultRef(vault)), [mine]);
        final result = await rig.container
            .read(vaultDeleterProvider)
            .delete(vault);
        expect(result, isA<VaultDeleteFailed>());
        expect(rig.of(LocalVaultRef(vault)), [mine]);
        expect(await _wi209Raw(_wi209LocalKey), local);
      },
    );
  });

  group('removing and editing a vault server (AC8)', () {
    final serverA = SavedServer(
      id: 'srv-${'a' * 4}',
      name: 'nas',
      url: 'http://nas.local:7878',
    );
    final serverB = SavedServer(
      id: 'srv-${'b' * 4}',
      name: 'office',
      url: 'http://office.local:7878',
    );

    Future<_Wi209Rig> rigWithServers({Map<String, Object> prefs = const {}}) =>
        _Wi209Rig.load(
          prefs: {
            _wi209ServersKey: _wi209ServersPref([serverA, serverB]),
            ...prefs,
          },
          tokens: {
            serverA.id: 'access-a',
            agentTokenStoreId(serverA.id): 'agent-a',
            serverB.id: 'access-b',
            agentTokenStoreId(serverB.id): 'agent-b',
          },
        );

    test('removeServer drops that server hosted entries and deletes its agent token', () async {
      final a1 = _wi209Dest(1);
      final a2 = _wi209Dest(2);
      final b1 = _wi209Dest(3);
      final local = _wi209Dest(4);
      final rig = await rigWithServers(
        prefs: {
          _wi209HostedKey: _wi209HostedValue({
            serverA.id: {
              'My Vault': [a1],
              'team notes': [a2],
            },
            serverB.id: {
              'My Vault': [b1],
            },
          }),
          _wi209LocalKey: _wi209LocalValue({
            _wi209Local: [local],
          }),
        },
      );
      expect(rig.of(HostedVaultRef(serverA.id, 'My Vault')), [a1]);
      final localBefore = await _wi209Raw(_wi209LocalKey);

      await rig.settings.removeServer(serverA.id);

      expect(rig.settings.state.savedServers.map((s) => s.id), [serverB.id]);
      expect(await _wi209Json(_wi209HostedKey), {
        'format': 1,
        'servers': {
          serverB.id: {
            'My Vault': [_wi209Wire(b1)],
          },
        },
      });
      expect(await _wi209Raw(_wi209LocalKey), localBefore);
      expect(rig.of(HostedVaultRef(serverA.id, 'My Vault')), isEmpty);
      expect(rig.of(HostedVaultRef(serverA.id, 'team notes')), isEmpty);
      expect(rig.of(HostedVaultRef(serverB.id, 'My Vault')), [b1]);

      // Exactly one delete of each of the server's token entries, and none
      // of the other server's.
      expect(rig.count('delete ${agentTokenStoreId(serverA.id)}'), 1);
      expect(rig.count('delete ${serverA.id}'), 1);
      expect(rig.count('delete ${agentTokenStoreId(serverB.id)}'), 0);
      expect(rig.count('delete ${serverB.id}'), 0);
      expect(rig.tokens.tokens.keys.toSet(), {
        serverB.id,
        agentTokenStoreId(serverB.id),
      });

      // A relaunch agrees.
      final container = await _wi209Relaunch();
      expect(
        container.read(
          desktopDestinationsProvider(HostedVaultRef(serverA.id, 'My Vault')),
        ),
        isEmpty,
      );
      expect(
        container.read(
          desktopDestinationsProvider(HostedVaultRef(serverB.id, 'My Vault')),
        ),
        [b1],
      );
    });

    test(
      'removeServer deletes the agent token of a server with no hosted entries',
      () async {
        final rig = await rigWithServers();
        await rig.settings.removeServer(serverB.id);
        expect(rig.count('delete ${agentTokenStoreId(serverB.id)}'), 1);
        expect(rig.count('delete ${serverB.id}'), 1);
        expect(rig.count('delete ${agentTokenStoreId(serverA.id)}'), 0);
        expect(rig.count('delete ${serverA.id}'), 0);
        expect(
          rig.tokens.tokens.containsKey(agentTokenStoreId(serverA.id)),
          isTrue,
        );
      },
    );

    test(
      'updateServer deletes the agent token only when the URL changes',
      () async {
        final rig = await rigWithServers();
        final agentA = agentTokenStoreId(serverA.id);

        // Name only, the same URL, and a new access token for the same URL
        // (directly and through saveServer): the agent token stays.
        await rig.settings.updateServer(serverA.id, name: 'renamed');
        await rig.settings.updateServer(serverA.id, url: serverA.url);
        await rig.settings.updateServer(
          serverA.id,
          url: serverA.url,
          token: 'access-a2',
        );
        await rig.settings.saveServer(
          name: 'nas again',
          url: serverA.url,
          token: 'access-a3',
        );
        expect(rig.count('delete $agentA'), 0);
        expect(rig.tokens.tokens[agentA], 'agent-a');

        // A changed URL deletes it, exactly once, and leaves the access
        // token and the other server alone.
        const moved = 'http://nas2.local:7878';
        await rig.settings.updateServer(serverA.id, url: moved);
        expect(rig.count('delete $agentA'), 1);
        expect(rig.tokens.tokens.containsKey(agentA), isFalse);
        expect(rig.count('delete ${serverA.id}'), 0);
        expect(rig.tokens.tokens[serverA.id], 'access-a3');
        expect(rig.count('delete ${agentTokenStoreId(serverB.id)}'), 0);
        expect(rig.settings.state.savedServers.first.url, moved);
      },
    );

    test('updateServer with a failing agent token delete keeps the old URL and access token', () async {
      SharedPreferences.setMockInitialValues({
        'memex.binary_path': 'fake-memex',
        _wi209ServersKey: _wi209ServersPref([serverA, serverB]),
      });
      final agentA = agentTokenStoreId(serverA.id);
      final store = _Wi209FailingDeleteStore(failOn: agentA, {
        serverA.id: 'access-a',
        agentA: 'agent-a',
        serverB.id: 'access-b',
      });
      final settings = await loadSettingsKeepingPickedBinary(tokenStore: store);
      final serversBefore = (await SharedPreferences.getInstance())
          .getStringList(_wi209ServersKey);

      await expectLater(
        settings.updateServer(
          serverA.id,
          name: 'moved',
          url: 'http://elsewhere.local:7878',
          token: 'access-new',
        ),
        throwsA(isA<StateError>()),
      );

      // Fails closed: the saved server still has its old URL and name, the
      // access token was not replaced, and the delete was tried once.
      expect(settings.state.savedServers.first.url, serverA.url);
      expect(settings.state.savedServers.first.name, serverA.name);
      expect(
        (await SharedPreferences.getInstance()).getStringList(_wi209ServersKey),
        serversBefore,
      );
      expect(store.tokens[serverA.id], 'access-a');
      expect(store.calls.where((c) => c == 'delete $agentA'), hasLength(1));
      expect(store.calls.where((c) => c.startsWith('write')), isEmpty);
      final relaunched = await relaunchSettings(tokenStore: FakeTokenStore());
      expect(relaunched.state.savedServers.first.url, serverA.url);
    });

    test(
      'updateServer deletes the agent token before it writes the new URL',
      () async {
        final rig = await rigWithServers();
        final agentA = agentTokenStoreId(serverA.id);
        // A listener on the settings sees the moment the new URL is stored:
        // the agent token must be gone by then.
        var agentTokenWhenUrlChanged = 'not seen';
        rig.settings.addListener((s) {
          if (s.savedServers.first.url == 'http://moved.local:7878') {
            agentTokenWhenUrlChanged = rig.tokens.tokens[agentA] ?? 'deleted';
          }
        }, fireImmediately: false);
        await rig.settings.updateServer(
          serverA.id,
          url: 'http://moved.local:7878',
          token: 'access-new',
        );
        expect(agentTokenWhenUrlChanged, 'deleted');
        expect(rig.tokens.tokens[serverA.id], 'access-new');
      },
    );

    test('updateServer keeps the agent token when only the spelling of the URL changes', () async {
      final rig = await rigWithServers();
      final agentA = agentTokenStoreId(serverA.id);
      await rig.settings.updateServer(
        serverA.id,
        url: 'HTTP://NAS.local:7878/',
      );
      expect(rig.count('delete $agentA'), 0);
      expect(rig.tokens.tokens[agentA], 'agent-a');
    });

    test('removeServer writes the hosted key only when the server had hosted entries', () async {
      final other = _wi209Dest(7);
      final hosted = _wi209HostedValue({
        serverB.id: {
          'My Vault': [other],
        },
      });
      final rig = await rigWithServers(prefs: {_wi209HostedKey: hosted});
      await rig.settings.removeServer(serverA.id);
      expect(await _wi209Raw(_wi209HostedKey), hosted);

      final bare = await rigWithServers();
      await bare.settings.removeServer(serverA.id);
      expect(await _wi209Raw(_wi209HostedKey), isNull);
      expect(await _wi209Raw(_wi209LocalKey), isNull);
    });

    test('removeServer deletes the agent token even when deleting the access token throws', () async {
      SharedPreferences.setMockInitialValues({
        'memex.binary_path': 'fake-memex',
        _wi209ServersKey: _wi209ServersPref([serverA]),
      });
      final store = _Wi209FailingDeleteStore(failOn: serverA.id, {
        serverA.id: 'access-a',
        agentTokenStoreId(serverA.id): 'agent-a',
      });
      final settings = await loadSettingsKeepingPickedBinary(tokenStore: store);
      await expectLater(
        settings.removeServer(serverA.id),
        throwsA(isA<StateError>()),
      );
      // The server is gone from settings, and the agent token was deleted
      // exactly once.
      expect(settings.state.savedServers, isEmpty);
      expect(
        store.calls.where(
          (c) => c == 'delete ${agentTokenStoreId(serverA.id)}',
        ),
        hasLength(1),
      );
      expect(store.tokens.containsKey(agentTokenStoreId(serverA.id)), isFalse);
    });
  });
}
