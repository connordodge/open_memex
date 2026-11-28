// WI #209 (A2, Spec #197 R68, TD5, ruling D14): the one-time migration of
// the #315 per-vault backup settings (`memex.vault_backups`, read only) to
// the desktop destination key `memex.local_vault_backups`
// (`{"format":1,"vaults":{path:[dest]}}`). It runs in `SettingsController.load`,
// once per path: a path with any entry under the new key, `[]` included, is
// never migrated again, and the old key stays byte-identical so a rolled-back
// v0.7.1 build still finds its single destination.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_settings_state.dart';
import 'package:open_memex_app/src/state/backup_state_reader.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/token_store_fakes.dart';

const _oldKey = 'memex.vault_backups';
const _localKey = 'memex.local_vault_backups';
const _hostedKey = 'memex.hosted_vault_backups';

const _vaultA = '/vaults/My Vault';
const _vaultB = '/vaults/bravo @home~1';
const _vaultC = '/vaults/charlie';
const _destA = '/backups/nas share/Open Memex Backups';
const _destB = '/Volumes/Big Disk/Open Memex Backups';

/// An old-key value written by hand, with spacing and key order no
/// `jsonEncode` would produce, so any rewrite of the old key shows.
String _oldValue(Map<String, String> entries) {
  final body = entries.entries
      .map((e) => '  ${jsonEncode(e.key)} :  ${e.value}')
      .join(' ,\n');
  return '{\n$body\n}';
}

/// `{enabled:true, destination:D, keep:K, automatic:A}` in an odd key order.
String _enabledEntry(String destination, {int keep = 12, bool auto = true}) =>
    '{"keep": $keep, "automatic": $auto, '
    '"destination": ${jsonEncode(destination)}, "enabled": true}';

Future<SettingsController> _load(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues({
    'memex.binary_path': 'fake-memex',
    ...prefs,
  });
  return loadSettingsKeepingPickedBinary(tokenStore: FakeTokenStore());
}

/// One container per controller: disposing a container disposes the
/// controller it overrides `settingsProvider` with, so a second container on
/// the same controller would dispose it twice at teardown.
final Expando<ProviderContainer> _containers = Expando<ProviderContainer>();

ProviderContainer _container(SettingsController c) {
  final cached = _containers[c];
  if (cached != null) return cached;
  final container = ProviderContainer(
    overrides: [settingsProvider.overrideWith((_) => c)],
  );
  addTearDown(container.dispose);
  return _containers[c] = container;
}

List<DesktopDestination> _destinations(SettingsController c, String path) =>
    _container(c).read(desktopDestinationsProvider(LocalVaultRef(path)));

/// A stored folder destination built from run-time values.
Map<String, Object?> _destJson(String id, {int keep = 14}) =>
    DesktopDestination(
      id: id,
      kind: DesktopDestinationKind.folder,
      path: '/backups/$id/Open Memex Backups',
      schedule: BackupScheduleDaily(BackupWallTime(2, id.length)),
      onlyWhenChanged: id.length.isEven,
      keep: keep,
    ).toJson();

Future<String?> _raw(String key) async =>
    (await SharedPreferences.getInstance()).getString(key);

Future<Object?> _json(String key) async {
  final text = await _raw(key);
  return text == null ? null : jsonDecode(text);
}

/// The stored `vaults` map of the new local key, or null when it is absent
/// or not the D14 shape.
Future<Map<String, Object?>?> _storedVaults() async {
  final stored = await _json(_localKey);
  if (stored is! Map || stored['format'] != 1) return null;
  final vaults = stored['vaults'];
  return vaults is Map<String, Object?> ? vaults : null;
}

Matcher _migrated({
  required String path,
  required int keep,
  required BackupSchedule schedule,
}) => isA<DesktopDestination>()
    .having((d) => d.path, 'path', path)
    .having((d) => d.keep, 'keep', keep)
    .having((d) => d.schedule, 'schedule', schedule)
    .having((d) => d.onlyWhenChanged, 'onlyWhenChanged', isTrue)
    .having((d) => d.id, 'id', isNotEmpty);

void main() {
  group('migration of an enabled old entry (AC1)', () {
    test('an enabled old entry migrates to one desktop destination with every_hours 24', () async {
      final old = _oldValue({_vaultA: _enabledEntry(_destA, keep: 12)});
      final c = await _load({_oldKey: old});

      final list = _destinations(c, _vaultA);
      expect(list, hasLength(1));
      expect(
        list.single,
        _migrated(
          path: _destA,
          keep: 12,
          schedule: const BackupScheduleEveryHours(24),
        ),
      );

      // The new key is written at once, in the D14 shape.
      final vaults = await _storedVaults();
      expect(vaults, isNotNull, reason: 'memex.local_vault_backups written');
      final stored = vaults![_vaultA];
      expect(stored, [list.single.toJson()]);
      expect(stored, [
        allOf(
          containsPair('path', _destA),
          containsPair('keep', 12),
          containsPair('schedule', {'kind': 'every_hours', 'hours': 24}),
          containsPair('only_when_changed', true),
        ),
      ]);

      // The old key is never written.
      expect(await _raw(_oldKey), old);
    });

    test('the migration leaves memex.vault_backups byte-identical', () async {
      final old = _oldValue({
        _vaultA: _enabledEntry(_destA, keep: 12),
        _vaultB: '{"enabled": false, "keep": 7}',
        _vaultC: '"not an entry"',
      });
      final c = await _load({_oldKey: old});
      expect(await _storedVaults(), isNotNull);
      expect(await _raw(_oldKey), old);

      // Saving, a relaunch and a second save leave it alone too.
      final container = _container(c);
      final saved = await container.read(saveDesktopDestinationsProvider)(
        LocalVaultRef(_vaultA),
        const [],
      );
      expect(saved, isTrue);
      expect(await _raw(_oldKey), old);
      await relaunchSettings(tokenStore: FakeTokenStore());
      expect(await _raw(_oldKey), old);
    });

    test(
      'an enabled old entry with missing keys migrates with the defaults',
      () async {
        final c = await _load({
          _oldKey: jsonEncode({
            _vaultA: {'enabled': true, 'destination': _destB},
          }),
        });
        expect(_destinations(c, _vaultA), [
          _migrated(
            path: _destB,
            keep: backupKeepDefault,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
      },
    );

    test(
      'each migrated vault gets its own destination with a distinct id',
      () async {
        final c = await _load({
          _oldKey: _oldValue({
            _vaultA: _enabledEntry(_destA, keep: 12),
            _vaultB: _enabledEntry(_destA, keep: 40),
          }),
        });
        final a = _destinations(c, _vaultA);
        final b = _destinations(c, _vaultB);
        expect(a, [
          _migrated(
            path: _destA,
            keep: 12,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
        expect(b, [
          _migrated(
            path: _destA,
            keep: 40,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
        expect(a.single.id, isNot(b.single.id));
        expect(
          (await _storedVaults())?.keys,
          unorderedEquals([_vaultA, _vaultB]),
        );
      },
    );

    test(
      'migrated vaults are listed by allDesktopDestinationsProvider',
      () async {
        final c = await _load({
          _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
        });
        final all = _container(c).read(allDesktopDestinationsProvider);
        expect(all.keys, contains(LocalVaultRef(_vaultA)));
        expect(all[LocalVaultRef(_vaultA)], [
          _migrated(
            path: _destA,
            keep: 12,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
      },
    );

    test('the migration writes nothing under the hosted key', () async {
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
      });
      expect(_destinations(c, _vaultA), hasLength(1));
      final hosted = await _json(_hostedKey);
      if (hosted != null) {
        expect(hosted, {'format': 1, 'servers': <String, Object?>{}});
      }
    });
  });

  group('migration of off, disabled and malformed entries (AC2)', () {
    test('automatic false migrates to schedule off', () async {
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry(_destA, auto: false)}),
      });
      expect(_destinations(c, _vaultA), [
        _migrated(path: _destA, keep: 12, schedule: const BackupScheduleOff()),
      ]);
      final vaults = await _storedVaults();
      expect(vaults?[_vaultA], [
        containsPair('schedule', {'kind': 'off'}),
      ]);
    });

    test('enabled false migrates to an empty list', () async {
      final old = _oldValue({
        _vaultA:
            '{"enabled": false, "destination": ${jsonEncode(_destA)}, '
            '"keep": 9, "automatic": true}',
        _vaultB: _enabledEntry(_destB),
      });
      final c = await _load({_oldKey: old});
      expect(_destinations(c, _vaultA), isEmpty);
      expect(_destinations(c, _vaultB), hasLength(1));
      final vaults = await _storedVaults();
      expect(vaults, isNotNull);
      expect(vaults!.containsKey(_vaultA), isTrue);
      expect(vaults[_vaultA], isEmpty);
      expect(await _raw(_oldKey), old);
    });

    test(
      'enabled true without a destination migrates to an empty list',
      () async {
        final c = await _load({
          _oldKey: _oldValue({
            _vaultA: '{"enabled": true, "destination": null, "keep": 9}',
            _vaultB: _enabledEntry(_destB),
          }),
        });
        expect(_destinations(c, _vaultA), isEmpty);
        expect(_destinations(c, _vaultB), hasLength(1));
        expect((await _storedVaults())?[_vaultA], isEmpty);
      },
    );

    final malformed = <(String, String)>[
      ('a string entry', '"text"'),
      ('a number entry', '42'),
      ('a list entry', '[1, 2]'),
      ('enabled of the wrong type', '{"enabled": "yes", "destination": "/d"}'),
      ('destination of the wrong type', '{"enabled": true, "destination": 5}'),
      (
        'keep of the wrong type',
        '{"enabled": true, "destination": "/d", "keep": "12"}',
      ),
      (
        'automatic of the wrong type',
        '{"enabled": true, "destination": "/d", "automatic": 1}',
      ),
    ];
    for (final (name, entry) in malformed) {
      test('a malformed old entry migrates to an empty list ($name)', () async {
        final old = _oldValue({_vaultA: entry, _vaultB: _enabledEntry(_destB)});
        final c = await _load({_oldKey: old});
        expect(_destinations(c, _vaultA), isEmpty);
        // The other vault still migrates.
        expect(_destinations(c, _vaultB), [
          _migrated(
            path: _destB,
            keep: 12,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
        final vaults = await _storedVaults();
        expect(vaults, isNotNull);
        expect(vaults!.containsKey(_vaultA), isTrue, reason: name);
        expect(vaults[_vaultA], isEmpty, reason: name);
        expect(await _raw(_oldKey), old);
      });
    }

    test(
      'an old key that is not a JSON object loads without throwing',
      () async {
        for (final bad in ['{not json', '', '[1, 2]', '"text"', 'null', '42']) {
          final c = await _load({_oldKey: bad});
          expect(_destinations(c, _vaultA), isEmpty, reason: bad);
          expect(c.state.memexBinaryPath, 'fake-memex', reason: bad);
          expect(await _raw(_oldKey), bad, reason: bad);
        }
        // Control: a good old key in the same run still migrates.
        final good = await _load({
          _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
        });
        expect(_destinations(good, _vaultA), hasLength(1));
      },
    );
  });

  group('the migration runs once per path (AC3)', () {
    test(
      'a second load does not migrate again and keeps the destination id',
      () async {
        final old = _oldValue({_vaultA: _enabledEntry(_destA)});
        final first = await _load({_oldKey: old});
        final migrated = _destinations(first, _vaultA);
        expect(migrated, hasLength(1));
        final storedAfterFirst = await _json(_localKey);

        final second = await relaunchSettings(tokenStore: FakeTokenStore());
        expect(_destinations(second, _vaultA), migrated);
        expect(await _json(_localKey), storedAfterFirst);
        expect(await _raw(_oldKey), old);
      },
    );

    test(
      'a removed migrated destination stays removed after a relaunch',
      () async {
        final old = _oldValue({_vaultA: _enabledEntry(_destA)});
        final c = await _load({_oldKey: old});
        expect(_destinations(c, _vaultA), hasLength(1));

        final saved = await _container(c).read(saveDesktopDestinationsProvider)(
          LocalVaultRef(_vaultA),
          const [],
        );
        expect(saved, isTrue);
        expect(_destinations(c, _vaultA), isEmpty);
        expect((await _storedVaults())?[_vaultA], isEmpty);

        final relaunched = await relaunchSettings(tokenStore: FakeTokenStore());
        expect(_destinations(relaunched, _vaultA), isEmpty);
        expect((await _storedVaults())?.containsKey(_vaultA), isTrue);
        expect((await _storedVaults())?[_vaultA], isEmpty);
        expect(await _raw(_oldKey), old);
      },
    );

    test(
      'a stored empty list counts as an entry and is not migrated',
      () async {
        final local = jsonEncode({
          'format': 1,
          'vaults': {_vaultA: <Object?>[]},
        });
        final old = _oldValue({
          _vaultA: _enabledEntry(_destA),
          _vaultB: _enabledEntry(_destB, keep: 5),
        });
        final c = await _load({_oldKey: old, _localKey: local});
        expect(_destinations(c, _vaultA), isEmpty);
        // The path with no entry under the new key still migrates.
        expect(_destinations(c, _vaultB), [
          _migrated(
            path: _destB,
            keep: 5,
            schedule: const BackupScheduleEveryHours(24),
          ),
        ]);
        final vaults = await _storedVaults();
        expect(vaults?[_vaultA], isEmpty);
        expect(vaults?[_vaultB], hasLength(1));
      },
    );

    test('a path with destinations under the new key keeps them over the old entry', () async {
      final kept = DesktopDestination(
        id: 'dest-${_vaultA.length}',
        kind: DesktopDestinationKind.folder,
        path: _destB,
        schedule: BackupScheduleDaily(BackupWallTime(3, 0)),
        onlyWhenChanged: false,
        keep: 3 * 7,
      );
      final local = jsonEncode({
        'format': 1,
        'vaults': {
          _vaultA: [kept.toJson()],
        },
      });
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
        _localKey: local,
      });
      expect(_destinations(c, _vaultA), [kept]);
      expect((await _storedVaults())?[_vaultA], [kept.toJson()]);
    });
  });

  group('the kind of a migrated destination (D36, AC1)', () {
    test('a migrated folder at a provider backup folder is that provider cloud destination', () async {
      final home = '/Users/${'tester'}';
      final cases = <(String, DesktopDestinationKind, BackupProvider?, String?)>[
        (
          '$home/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups',
          DesktopDestinationKind.cloud,
          BackupProvider.icloud,
          null,
        ),
        (
          '$home/Library/CloudStorage/GoogleDrive-person@example.com/My Drive/Open Memex Backups',
          DesktopDestinationKind.cloud,
          BackupProvider.googleDrive,
          'person@example.com',
        ),
        (
          '$home/Library/CloudStorage/OneDrive-Example Corp/Open Memex Backups',
          DesktopDestinationKind.cloud,
          BackupProvider.oneDrive,
          'Example Corp',
        ),
        // Trailing slashes are ignored for the match; the path is kept as
        // stored.
        (
          '$home/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups//',
          DesktopDestinationKind.cloud,
          BackupProvider.icloud,
          null,
        ),
        // Any other folder is a chosen folder.
        (_destA, DesktopDestinationKind.folder, null, null),
        (
          '$home/Library/Mobile Documents/com~apple~CloudDocs/Elsewhere',
          DesktopDestinationKind.folder,
          null,
          null,
        ),
        (
          '$home/Library/CloudStorage/GoogleDrive-person@example.com/My Drive/Open Memex Backups/sub',
          DesktopDestinationKind.folder,
          null,
          null,
        ),
        (
          '$home/Library/CloudStorage/OneDrive-Example Corp/Other',
          DesktopDestinationKind.folder,
          null,
          null,
        ),
      ];
      final c = await _load({
        _oldKey: _oldValue({
          for (var i = 0; i < cases.length; i++)
            '/vaults/kind $i': _enabledEntry(cases[i].$1),
        }),
      });
      for (var i = 0; i < cases.length; i++) {
        final (path, kind, provider, account) = cases[i];
        final list = _destinations(c, '/vaults/kind $i');
        expect(list, hasLength(1), reason: path);
        expect(list.single.path, path, reason: path);
        expect(list.single.kind, kind, reason: path);
        expect(list.single.provider, provider, reason: path);
        expect(list.single.account, account, reason: path);
      }
    });
  });

  group('what the migration and the loader leave alone', () {
    test('an enabled old entry with an empty destination migrates to an empty list', () async {
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry('')}),
      });
      expect(_destinations(c, _vaultA), isEmpty);
      expect((await _storedVaults())?.containsKey(_vaultA), isTrue);
    });

    test('a load with nothing to migrate writes neither new key', () async {
      await _load({});
      expect(await _raw(_localKey), isNull);
      expect(await _raw(_hostedKey), isNull);

      final noEntries = _oldValue({});
      await _load({_oldKey: noEntries});
      expect(await _raw(_localKey), isNull);
      expect(await _raw(_hostedKey), isNull);
    });

    test('a load where every old path is already stored leaves the new key byte-identical', () async {
      final local =
          '{ "format" : 1 ,\n "vaults" : { ${jsonEncode(_vaultA)} : [] } }';
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
        _localKey: local,
      });
      expect(await _raw(_localKey), local);
      expect(await _raw(_hostedKey), isNull);
      expect(_destinations(c, _vaultA), isEmpty);
    });

    test('a new key that is not format 1 reads as no destinations', () async {
      final kept = _destJson('format-two');
      final c = await _load({
        _localKey: jsonEncode({
          'format': 2,
          'vaults': {
            _vaultA: [kept],
          },
        }),
        _hostedKey: jsonEncode({
          'format': 2,
          'servers': {
            'srv-1': {
              'My Vault': [kept],
            },
          },
        }),
      });
      expect(_destinations(c, _vaultA), isEmpty);
      expect(
        _container(c).read(
          desktopDestinationsProvider(HostedVaultRef('srv-1', 'My Vault')),
        ),
        isEmpty,
      );
    });

    test(
      'one undecodable stored destination is dropped and its siblings are kept',
      () async {
        final first = _destJson('first');
        final last = _destJson('last', keep: 21);
        final c = await _load({
          _localKey: jsonEncode({
            'format': 1,
            'vaults': {
              _vaultA: [
                first,
                {'id': 'broken'},
                'not an object',
                {...(_destJson('bad-keep')), 'keep': 0},
                last,
              ],
            },
          }),
        });
        expect(_destinations(c, _vaultA).map((d) => d.id), ['first', 'last']);
        expect(_destinations(c, _vaultA).last.keep, 21);
      },
    );

    test('a stored value that is not a list reads as an empty entry the migration skips', () async {
      final c = await _load({
        _oldKey: _oldValue({_vaultA: _enabledEntry(_destA)}),
        _localKey: jsonEncode({
          'format': 1,
          'vaults': {_vaultA: 'oops'},
        }),
      });
      expect(_destinations(c, _vaultA), isEmpty);
    });

    test('a hosted server entry that is not an object is skipped and the others load', () async {
      final mine = _destJson('hosted-one');
      final c = await _load({
        _hostedKey: jsonEncode({
          'format': 1,
          'servers': {
            'srv-bad': 'oops',
            'srv-good': {
              'My Vault': [mine],
              'Other': 'oops',
            },
          },
        }),
      });
      final container = _container(c);
      expect(
        container
            .read(
              desktopDestinationsProvider(
                HostedVaultRef('srv-good', 'My Vault'),
              ),
            )
            .map((d) => d.id),
        ['hosted-one'],
      );
      expect(
        container.read(
          desktopDestinationsProvider(HostedVaultRef('srv-good', 'Other')),
        ),
        isEmpty,
      );
      expect(
        container.read(
          desktopDestinationsProvider(HostedVaultRef('srv-bad', 'My Vault')),
        ),
        isEmpty,
      );
    });

    test('allDesktopDestinationsProvider leaves out a vault whose stored list is empty', () async {
      final c = await _load({
        _localKey: jsonEncode({
          'format': 1,
          'vaults': {
            _vaultA: <Object?>[],
            _vaultB: [_destJson('b1')],
          },
        }),
        _hostedKey: jsonEncode({
          'format': 1,
          'servers': {
            'srv-1': {
              'Empty': <Object?>[],
              'Full': [_destJson('h1')],
            },
          },
        }),
      });
      final all = _container(c).read(allDesktopDestinationsProvider);
      expect(all.keys.toSet(), {
        LocalVaultRef(_vaultB),
        HostedVaultRef('srv-1', 'Full'),
      });
      // The empty entries are still stored.
      expect(_destinations(c, _vaultA), isEmpty);
      expect((await _storedVaults())?.containsKey(_vaultA), isTrue);
    });

    test(
      'removeDesktopDestinations of a vault with no entry writes nothing',
      () async {
        final c = await _load({});
        await c.removeDesktopDestinations(LocalVaultRef(_vaultA));
        await c.removeDesktopDestinations(HostedVaultRef('srv-1', 'My Vault'));
        expect(await _raw(_localKey), isNull);
        expect(await _raw(_hostedKey), isNull);
      },
    );

    test('setDesktopDestinations of an empty list stores an empty entry that survives a relaunch', () async {
      final c = await _load({});
      expect(
        await c.setDesktopDestinations(LocalVaultRef(_vaultA), const []),
        isTrue,
      );
      expect((await _storedVaults())?[_vaultA], isEmpty);
      final relaunched = await relaunchSettings(tokenStore: FakeTokenStore());
      expect(_destinations(relaunched, _vaultA), isEmpty);
      expect((await _storedVaults())?.containsKey(_vaultA), isTrue);
    });
  });

  group('history carries over (AC4)', () {
    test(
      'a migrated destination finds the vault backup-state.json history',
      () async {
        final root = await Directory.systemTemp.createTemp('memex_209_');
        addTearDown(() => root.delete(recursive: true));
        final vault = p.join(root.path, 'My Vault');
        await Directory(vault).create();
        final fixture = File('test/fixtures/backup/backup_state.json');
        await fixture.copy(p.join(vault, 'backup-state.json'));

        // Two history entries from the shared fixture, chosen at run time.
        final keys =
            ((jsonDecode(await fixture.readAsString())
                        as Map<String, Object?>)['destinations']!
                    as Map<String, Object?>)
                .keys;
        final cloud = keys.firstWhere((k) => k.contains('Mobile Documents'));
        final disk = keys.firstWhere((k) => k.startsWith('/Volumes/backups'));

        final other = p.join(root.path, 'Other Vault');
        await Directory(other).create();
        await fixture.copy(p.join(other, 'backup-state.json'));

        final c = await _load({
          _oldKey: _oldValue({
            vault: _enabledEntry(cloud, keep: 12),
            other: _enabledEntry(disk, keep: 4, auto: false),
          }),
        });

        const reader = FileBackupStateReader();
        for (final (path, dest, result) in [
          (vault, cloud, 'backup_failed'),
          (other, disk, 'backup_destination_unavailable'),
        ]) {
          final list = _destinations(c, path);
          expect(list, hasLength(1), reason: path);
          expect(list.single.path, dest);
          final status = await reader.read(
            vaultPath: path,
            destination: list.single.path,
          );
          expect(status, isNotNull, reason: dest);
          expect(status!.lastResult, result);
        }
      },
    );
  });
}
