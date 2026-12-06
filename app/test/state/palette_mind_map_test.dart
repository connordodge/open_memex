// WI #361 (A7, Spec #349 R75, R76; board D3-19; pack 361 "Command
// palette"): the Command palette's mind map additions.
// - `PaletteCommand.newMindMap` reads `New mind map`, sits right after New
//   note and before New canvas, describes itself as `Creates a mind map and
//   opens it with the central idea ready to type.`, and is a write command
//   (absent on a vault that can't be written).
// - The Notes and Recent source gives a note whose role is `mind-map`
//   (`NoteTitle.role`) the kind `PaletteNoteKind.mindMap`; other notes keep
//   theirs.
//
// Seams: #77's command and titles sources in a plain ProviderContainer over a
// LocalVaultAccess on a FakeVaultDb (a CLI makes it writable), a FakeClock.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart';
import 'package:open_memex_app/src/state/palette_commands.dart';
import 'package:open_memex_app/src/state/palette_titles.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/daily_seed.dart';
import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';

const _vaultPath = '/vaults/My Vault';
final _now = DateTime(2026, 12, 5, 9);

int _hoursAgo(int hours) =>
    _now.subtract(Duration(hours: hours)).millisecondsSinceEpoch;

ProviderContainer _container({required bool canWrite, FakeVaultDb? db}) {
  final vault = db ?? FakeVaultDb.v5();
  addTearDown(vault.close);
  final cli = canWrite ? FakeMemexCli() : null;
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => const LocalVaultRef(_vaultPath)),
      vaultDbProvider.overrideWithValue(vault),
      memexCliProvider.overrideWithValue(null),
      clockProvider.overrideWithValue(FakeClock(_now)),
      uiStateStoreProvider.overrideWithValue(null),
      vaultAccessProvider.overrideWith(
        (_) => LocalVaultAccess(vaultPath: _vaultPath, db: vault, cli: cli),
      ),
      paletteCommandsOverride,
      paletteTitlesOverride,
    ],
  );
  addTearDown(c.dispose);
  c.listen(paletteCommandsSourceProvider, (_, _) {});
  c.listen(paletteTitlesSourceProvider, (_, _) {});
  return c;
}

List<CommandItem> _commands(ProviderContainer c, String query) =>
    c.read(paletteCommandsSourceProvider)(query);

void main() {
  group('AC5 the New mind map command (R75, D3-19)', () {
    test('New mind map is listed right after New note and before New canvas with its label', () {
      final c = _container(canWrite: true);

      final rows = _commands(c, '');
      final commands = [for (final r in rows) r.command];
      expect(commands.take(3), [
        PaletteCommand.newNote,
        PaletteCommand.newMindMap,
        PaletteCommand.newCanvas,
      ]);
      final row = rows[1];
      expect(row.label, 'New mind map');
      expect(
        row.id,
        const PaletteItemId(PaletteItemKind.command, 'newMindMap'),
      );
      expect(PaletteCommand.newMindMap.label(), 'New mind map');
      expect(
        PaletteCommand.values.indexOf(PaletteCommand.newMindMap),
        PaletteCommand.values.indexOf(PaletteCommand.newNote) + 1,
      );
      expect(
        PaletteCommand.values.indexOf(PaletteCommand.newCanvas),
        PaletteCommand.values.indexOf(PaletteCommand.newMindMap) + 1,
      );
    });

    test('New mind map describes itself as creating a mind map with the central idea ready to type', () {
      expect(
        PaletteCommand.newMindMap.description(
          vaultName: 'field-notes',
          today: '2026-12-05',
        ),
        'Creates a mind map and opens it with the central idea ready to type.',
      );
    });

    test('New mind map is absent on a vault that cannot be written', () {
      final writable = _container(canWrite: true);
      expect([
        for (final r in _commands(writable, '')) r.command,
      ], contains(PaletteCommand.newMindMap));

      final readOnly = _container(canWrite: false);

      final commands = [for (final r in _commands(readOnly, '')) r.command];
      expect(commands, isNot(contains(PaletteCommand.newMindMap)));
      expect(commands, isNot(contains(PaletteCommand.newNote)));
      expect(
        [for (final r in _commands(readOnly, 'mind map')) r.command],
        isNot(contains(PaletteCommand.newMindMap)),
        reason: 'typing does not bring it back',
      );
    });

    test('typing mind lists New mind map', () {
      final c = _container(canWrite: true);
      final rows = _commands(c, 'mind');
      expect(rows, isNotEmpty);
      expect(rows.first.command, PaletteCommand.newMindMap);
      expect(rows.first.matched, isNotEmpty);
    });
  });

  group('AC17 palette results of maps (R76)', () {
    test('palette titles give a mind map note the mindMap kind and other notes keep theirs', () async {
      final db = FakeVaultDb.v5()
        ..seedNote(
          id: 'm-lisbon',
          title: 'Trip to Lisbon',
          role: 'mind-map',
          updatedAt: _hoursAgo(1),
        )
        ..seedNote(
          id: 't-travel',
          title: 'Travel topics',
          role: 'topic',
          updatedAt: _hoursAgo(2),
        )
        ..seedNote(
          id: 'n-packing',
          title: 'Packing list',
          updatedAt: _hoursAgo(3),
        );
      db.seedDailyNote('2026-12-04', id: 'd-friday', updatedAt: _hoursAgo(4));
      final c = _container(canWrite: true, db: db);
      await pumpEventQueue();

      final recent = {
        for (final r in c.read(paletteTitlesSourceProvider)('')) r.noteId: r,
      };
      expect(recent['m-lisbon']!.kind, PaletteNoteKind.mindMap);
      expect(recent['t-travel']!.kind, PaletteNoteKind.note);
      expect(recent['n-packing']!.kind, PaletteNoteKind.note);
      expect(recent['d-friday']!.kind, PaletteNoteKind.daily);

      final typed = c.read(paletteTitlesSourceProvider)('lisbon');
      expect(typed.map((r) => r.noteId), ['m-lisbon']);
      expect(typed.single.kind, PaletteNoteKind.mindMap);
      expect(typed.single.title, 'Trip to Lisbon');
    });

    test('a mind map result meta reads mind map and its age and a note meta keeps its kind', () async {
      final db = FakeVaultDb.v5()
        ..seedNote(
          id: 'm-lisbon',
          title: 'Trip to Lisbon',
          role: 'mind-map',
          updatedAt: _hoursAgo(1),
        )
        ..seedNote(
          id: 'n-packing',
          title: 'Packing list',
          updatedAt: _hoursAgo(3),
        );
      final c = _container(canWrite: true, db: db);
      await pumpEventQueue();

      final recent = {
        for (final r in c.read(paletteTitlesSourceProvider)('')) r.noteId: r,
      };
      expect(recent['m-lisbon']!.meta, 'mind map · 1 h ago');
      expect(recent['n-packing']!.meta, 'note · 3 h ago');
      final typed = c.read(paletteTitlesSourceProvider)('lisbon');
      expect(typed.single.meta, 'mind map · 1 h ago');
    });
  });
}
