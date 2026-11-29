// WI #215 (U2, Spec #197 R5, R7; rulings L-214-1, L-215-2): a desktop
// destination write that fails. The settings write (`SettingsController`)
// puts back each changed vault's previous entry and reports false when
// `SharedPreferences` throws or refuses, and the live backups controller over
// it therefore reports a refused add and leaves a removed destination listed,
// so the add page says "couldn't save" (not "already a destination") and the
// remove dialog stays open. Every test drives the real settings and the real
// `LiveBackupsController`; only the disk fails (`FlakyPrefsStore`).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_delete.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/state/vault_trash.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/backup_harness.dart';
import '../support/flaky_prefs_store.dart';
import '../support/fake_vault_trash.dart';
import '../support/font_fetch_hold.dart';
import '../support/token_store_fakes.dart';

const _localKey = 'memex.local_vault_backups';
const _hostedKey = 'memex.hosted_vault_backups';

const _hostedA = HostedVaultRef('srv-a', 'work');
const _hostedB = HostedVaultRef('srv-b', 'notes');

/// A folder destination built from run-time values.
DesktopDestination _dest(String id, {int keep = 30}) => DesktopDestination(
  id: id,
  kind: DesktopDestinationKind.folder,
  path: p.posix.join('/backups', id, 'Open Memex Backups'),
  schedule: BackupScheduleDaily(BackupWallTime(3, id.length)),
  onlyWhenChanged: id.length.isEven,
  keep: keep,
);

List<String> _ids(Iterable<DesktopDestination> list) => [
  for (final d in list) d.id,
];

/// The settings, loaded over mock prefs, with the failing store installed.
Future<(SettingsController, FlakyPrefsStore)> _settings({
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({
    'memex.binary_path': 'fake-memex',
    ...prefs,
  });
  final settings = await loadSettingsKeepingPickedBinary(
    tokenStore: FakeTokenStore(),
  );
  addTearDown(settings.dispose);
  return (settings, await FlakyPrefsStore.install());
}

List<DesktopDestination>? _listOf(SettingsController c, VaultRef vault) =>
    c.state.desktopDestinations[vault];

/// A real folder to open as the local vault (the controller checks it).
LocalVaultRef _localVault() {
  final root = Directory.systemTemp.createTempSync('wi215-');
  addTearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });
  final dir = Directory(p.join(root.path, 'journal'))..createSync();
  return LocalVaultRef(dir.path);
}

/// The live controller over real settings with the failing store, [vault]
/// open and listing [first] (saved while the disk still works).
Future<(BackupsController, FlakyPrefsStore, ProviderContainer)> _live(
  VaultRef vault, {
  required List<DesktopDestination> first,
}) async {
  final h = await createBackupContainer(vault: vault);
  final store = await FlakyPrefsStore.install();
  final controller = h.container.read(backupsControllerProvider.notifier);
  for (final d in first) {
    expect(await controller.addDesktopDestination(vault, d), isTrue);
  }
  return (controller, store, h.container);
}

void main() {
  holdFontFetches();

  group('the settings write of a desktop destination list', () {
    for (final c in <(String, PrefsWrite, VaultRef, String)>[
      (
        'a local list write that throws puts the previous list back and reports false',
        PrefsWrite.throws,
        const LocalVaultRef('/vaults/My Vault'),
        _localKey,
      ),
      (
        'a local list write that is refused puts the previous list back and reports false',
        PrefsWrite.refuses,
        const LocalVaultRef('/vaults/My Vault'),
        _localKey,
      ),
      (
        'a hosted list write that throws puts the previous list back and reports false',
        PrefsWrite.throws,
        _hostedA,
        _hostedKey,
      ),
      (
        'a hosted list write that is refused puts the previous list back and reports false',
        PrefsWrite.refuses,
        _hostedA,
        _hostedKey,
      ),
    ]) {
      test(c.$1, () async {
        final (settings, store) = await _settings();
        final before = [_dest('d1'), _dest('d2')];
        expect(await settings.setDesktopDestinations(c.$3, before), isTrue);
        final storedBefore = await store.stored(c.$4);
        expect(storedBefore, isNotNull);

        store.mode = c.$2;
        final saved = await settings.setDesktopDestinations(c.$3, [
          ...before,
          _dest('d3'),
        ]);

        expect(saved, isFalse);
        expect(_ids(_listOf(settings, c.$3)!), ['d1', 'd2']);
        expect(
          await store.stored(c.$4),
          storedBefore,
          reason: 'nothing was stored',
        );
      });
    }

    for (final c in <(String, PrefsWrite)>[
      (
        'a failed first write for a vault leaves it without an entry after a throw',
        PrefsWrite.throws,
      ),
      (
        'a failed first write for a vault leaves it without an entry after a refusal',
        PrefsWrite.refuses,
      ),
    ]) {
      test(c.$1, () async {
        final (settings, store) = await _settings();
        store.mode = c.$2;

        final saved = await settings.setDesktopDestinations(_hostedA, [
          _dest('d1'),
        ]);

        expect(saved, isFalse);
        expect(settings.state.desktopDestinations, isNot(contains(_hostedA)));
        expect(settings.state.desktopDestinations, isEmpty);
      });
    }

    test('a list the limit refuses writes nothing', () async {
      final (settings, store) = await _settings();

      final saved = await settings.setDesktopDestinations(_hostedA, [
        for (var i = 0; i < 9; i++) _dest('d$i'),
      ]);

      expect(saved, isFalse);
      expect(store.writes, isEmpty);
      expect(settings.state.desktopDestinations, isEmpty);
    });

    test('a saved list is the stored list and reports true', () async {
      final (settings, store) = await _settings();

      final saved = await settings.setDesktopDestinations(_hostedA, [
        _dest('d1'),
      ]);

      expect(saved, isTrue);
      expect(_ids(_listOf(settings, _hostedA)!), ['d1']);
      expect(store.writes, [_hostedKey]);
      final stored = jsonDecode((await store.stored(_hostedKey))!);
      expect(stored, isA<Map>().having((m) => m['format'], 'format', 1));
    });

    for (final c in <(String, PrefsWrite)>[
      (
        'a removal whose write throws puts the entry back and reports false',
        PrefsWrite.throws,
      ),
      (
        'a removal whose write is refused puts the entry back and reports false',
        PrefsWrite.refuses,
      ),
    ]) {
      test(c.$1, () async {
        final (settings, store) = await _settings();
        await settings.setDesktopDestinations(_hostedA, [_dest('d1')]);
        await settings.setDesktopDestinations(_hostedB, [_dest('d2')]);
        final storedBefore = await store.stored(_hostedKey);

        store.mode = c.$2;
        final removed = await settings.removeDesktopDestinations(_hostedA);

        expect(removed, isFalse);
        expect(_ids(_listOf(settings, _hostedA)!), ['d1']);
        expect(_ids(_listOf(settings, _hostedB)!), ['d2']);
        expect(await store.stored(_hostedKey), storedBefore);
      });
    }

    test(
      'a removal that is saved drops only that vault and reports true',
      () async {
        final (settings, _) = await _settings();
        await settings.setDesktopDestinations(_hostedA, [_dest('d1')]);
        await settings.setDesktopDestinations(_hostedB, [_dest('d2')]);

        final removed = await settings.removeDesktopDestinations(_hostedA);

        expect(removed, isTrue);
        expect(settings.state.desktopDestinations, isNot(contains(_hostedA)));
        expect(_ids(_listOf(settings, _hostedB)!), ['d2']);
      },
    );

    test(
      'removing a vault with no entry reports true and writes nothing',
      () async {
        final (settings, store) = await _settings();
        store.mode = PrefsWrite.throws;

        final removed = await settings.removeDesktopDestinations(_hostedA);

        expect(removed, isTrue);
        expect(store.writes, isEmpty);
      },
    );

    test(
      'removing a vault with an empty list entry is a write that can fail',
      () async {
        final (settings, store) = await _settings();
        await settings.setDesktopDestinations(_hostedA, const []);
        expect(settings.state.desktopDestinations, contains(_hostedA));

        store.mode = PrefsWrite.refuses;
        final removed = await settings.removeDesktopDestinations(_hostedA);

        expect(removed, isFalse);
        expect(_listOf(settings, _hostedA), isEmpty);
        expect(settings.state.desktopDestinations, contains(_hostedA));
      },
    );

    for (final c in <(String, PrefsWrite)>[
      (
        'another vault changed while a failing write is in flight keeps its change when the write throws',
        PrefsWrite.throws,
      ),
      (
        'another vault changed while a failing write is in flight keeps its change when the write is refused',
        PrefsWrite.refuses,
      ),
    ]) {
      test(c.$1, () async {
        final (settings, store) = await _settings();
        await settings.setDesktopDestinations(_hostedA, [_dest('a1')]);
        final gate = Completer<void>();
        final first = store.writes.length;
        store.decide = (number, key) async {
          if (number != first) return PrefsWrite.saves;
          await gate.future;
          return c.$2;
        };

        final failing = settings.setDesktopDestinations(_hostedA, [
          _dest('a1'),
          _dest('a2'),
        ]);
        final other = await settings.setDesktopDestinations(_hostedB, [
          _dest('b1'),
        ]);
        expect(other, isTrue);
        gate.complete();

        expect(await failing, isFalse);
        expect(_ids(_listOf(settings, _hostedA)!), ['a1']);
        expect(_ids(_listOf(settings, _hostedB)!), ['b1']);
      });
    }

    test('a later write to the same vault is not rolled back by an earlier failing one', () async {
      final (settings, store) = await _settings();
      await settings.setDesktopDestinations(_hostedA, [_dest('a1')]);
      final gate = Completer<void>();
      final first = store.writes.length;
      store.decide = (number, key) async {
        if (number != first) return PrefsWrite.saves;
        await gate.future;
        return PrefsWrite.throws;
      };

      final failing = settings.setDesktopDestinations(_hostedA, [
        _dest('a1'),
        _dest('a2'),
      ]);
      final later = await settings.setDesktopDestinations(_hostedA, [
        _dest('a1'),
        _dest('a3'),
      ]);
      expect(later, isTrue);
      gate.complete();

      expect(await failing, isFalse);
      expect(_ids(_listOf(settings, _hostedA)!), ['a1', 'a3']);
    });

    test('a failed write while another is in flight puts back the vault it changed', () async {
      // The reverse order of the two above: the failing write is the later one.
      final (settings, store) = await _settings();
      final gate = Completer<void>();
      store.decide = (number, key) async {
        if (number == 0) {
          await gate.future;
          return PrefsWrite.saves;
        }
        return PrefsWrite.throws;
      };

      final okWrite = settings.setDesktopDestinations(_hostedA, [_dest('a1')]);
      final failing = await settings.setDesktopDestinations(_hostedB, [
        _dest('b1'),
      ]);
      gate.complete();

      expect(failing, isFalse);
      expect(await okWrite, isTrue);
      expect(_ids(_listOf(settings, _hostedA)!), ['a1']);
      expect(settings.state.desktopDestinations, isNot(contains(_hostedB)));
    });

    test('removing a server whose destinations cannot be rewritten rethrows and keeps them listed', () async {
      final (settings, store) = await _settings(
        prefs: {
          'memex.vault_servers': [
            for (final id in ['srv-a', 'srv-b'])
              jsonEncode({'id': id, 'name': id, 'url': 'http://$id.test:7878'}),
          ],
        },
      );
      await settings.setDesktopDestinations(_hostedA, [_dest('a1')]);
      await settings.setDesktopDestinations(_hostedB, [_dest('b1')]);
      store.decide = (number, key) =>
          key == _hostedKey ? PrefsWrite.throws : PrefsWrite.saves;

      await expectLater(settings.removeServer('srv-a'), throwsStateError);

      expect(_ids(_listOf(settings, _hostedA)!), ['a1']);
      expect(_ids(_listOf(settings, _hostedB)!), ['b1']);
      expect(settings.state.savedServers.map((s) => s.id), ['srv-b']);
    });

    test(
      'removing a server drops its destinations and keeps the other servers',
      () async {
        final (settings, _) = await _settings(
          prefs: {
            'memex.vault_servers': [
              for (final id in ['srv-a', 'srv-b'])
                jsonEncode({
                  'id': id,
                  'name': id,
                  'url': 'http://$id.test:7878',
                }),
            ],
          },
        );
        await settings.setDesktopDestinations(_hostedA, [_dest('a1')]);
        await settings.setDesktopDestinations(_hostedB, [_dest('b1')]);

        await settings.removeServer('srv-a');

        expect(settings.state.desktopDestinations, isNot(contains(_hostedA)));
        expect(_ids(_listOf(settings, _hostedB)!), ['b1']);
      },
    );
  });

  group('the live controller over a settings write that fails', () {
    for (final c in <(String, PrefsWrite)>[
      (
        'an add whose settings write throws is refused and lists no row',
        PrefsWrite.throws,
      ),
      (
        'an add whose settings write is refused is refused and lists no row',
        PrefsWrite.refuses,
      ),
    ]) {
      test(c.$1, () async {
        final vault = _localVault();
        final (controller, store, container) = await _live(
          vault,
          first: [_dest('d1')],
        );
        store.mode = c.$2;

        final added = await controller.addDesktopDestination(
          vault,
          _dest('d2'),
        );

        expect(added, isFalse);
        expect(
          _ids(_listOf(container.read(settingsProvider.notifier), vault)!),
          ['d1'],
        );
        expect(
          [for (final d in controller.viewOf(vault).desktop) d.id],
          ['d1'],
        );

        // The disk works again: the same add is not a duplicate of itself.
        store.mode = PrefsWrite.saves;
        expect(
          await controller.addDesktopDestination(vault, _dest('d2')),
          isTrue,
        );
        expect(
          [for (final d in controller.viewOf(vault).desktop) d.id],
          ['d1', 'd2'],
        );
      });
    }

    test('a refused add of a hosted vault lists no row either', () async {
      final h = await createBackupContainer(vault: _hostedA, noHostedApi: true);
      final store = await FlakyPrefsStore.install();
      final controller = h.container.read(backupsControllerProvider.notifier);
      store.mode = PrefsWrite.refuses;

      final added = await controller.addDesktopDestination(
        _hostedA,
        _dest('d1'),
      );

      expect(added, isFalse);
      expect(controller.viewOf(_hostedA).desktop, isEmpty);
    });

    for (final c in <(String, PrefsWrite)>[
      (
        'a removal whose settings write throws leaves the row listed',
        PrefsWrite.throws,
      ),
      (
        'a removal whose settings write is refused leaves the row listed',
        PrefsWrite.refuses,
      ),
    ]) {
      test(c.$1, () async {
        final vault = _localVault();
        final (controller, store, container) = await _live(
          vault,
          first: [_dest('d1'), _dest('d2')],
        );
        store.mode = c.$2;

        await controller.removeDesktopDestination(vault, 'd1');

        expect(
          [for (final d in controller.viewOf(vault).desktop) d.id],
          ['d1', 'd2'],
        );
        expect(
          _ids(_listOf(container.read(settingsProvider.notifier), vault)!),
          ['d1', 'd2'],
        );

        // The disk works again: the retry removes it.
        store.mode = PrefsWrite.saves;
        await controller.removeDesktopDestination(vault, 'd1');
        expect(
          [for (final d in controller.viewOf(vault).desktop) d.id],
          ['d2'],
        );
      });
    }

    test(
      'an update whose settings write is refused keeps the stored values',
      () async {
        final vault = _localVault();
        final (controller, store, _) = await _live(
          vault,
          first: [_dest('d1', keep: 30)],
        );
        store.mode = PrefsWrite.refuses;

        final updated = await controller.updateDesktopDestination(
          vault,
          _dest('d1', keep: 7),
        );

        expect(updated, isFalse);
        expect(controller.viewOf(vault).desktop.single.keep, 30);
      },
    );
  });

  test('deleting a vault whose destination entry cannot be dropped still completes and keeps the entry', () async {
    // L-215-2: the vault is gone after the Trash call, so a failed
    // destination write is swallowed, not thrown; the entry stays listed.
    final root = Directory.systemTemp.createTempSync('wi215-');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Best effort.
      }
    });
    final vault = Directory(p.join(root.path, 'My Vaults', 'alpha'))
      ..createSync(recursive: true);
    for (final f in ['manifest.json', 'memex.db']) {
      File(p.join(vault.path, f)).writeAsStringSync('{"v":1}');
    }
    final ref = LocalVaultRef(vault.path);
    final (settings, store) = await _settings();
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith((_) => settings),
        vaultTrashProvider.overrideWithValue(FakeVaultTrash()),
      ],
    );
    // Not disposed here: `_settings` disposes the controller it overrides.
    await settings.setDesktopDestinations(ref, [_dest('d1')]);
    store.decide = (number, key) =>
        key == _localKey ? PrefsWrite.refuses : PrefsWrite.saves;

    final result = await container
        .read(vaultDeleterProvider)
        .delete(vault.path);

    expect(result, isA<VaultDeleted>());
    expect(_ids(_listOf(settings, ref)!), ['d1']);
  });
}
