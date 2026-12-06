// WI #371 (C1) / #361 (A7), Spec #349 TD8, D5, D8: `mindMapsAsyncProvider`
// reads the open vault's notes with role `mind-map` (limit 200), keeps only
// the rows whose role is `mind-map` even when the access answers others (an
// older server ignores `?role=`), keeps the access's order, and reads again
// on a vault revision bump. The notes double extends the local domain class
// (D21).
//
// WI #361 (A7, Spec #349 R74, TD8, D8): `mindMapsAsyncProvider`, the open
// vault's mind maps for the sidebar section. It reads
// `listNotes(role: 'mind-map')` and keeps only the rows whose `role` is
// `mind-map`, so an older server that ignores `?role=` can't list other
// notes as maps; it reads again on every `vaultRevisionProvider` bump.
//
// Seams: a notes domain (extends LocalNotesAccess, D21) that records each
// `listNotes` role and answers every row whatever the role asked, as an
// older server does. Invented note text only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/mind_map_list.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/fake_clock.dart';
import '../support/fake_vault_db.dart';

const _wi371Vault = LocalVaultRef('/vaults/My Vault');

/// A notes domain whose `listNotes` records each call and answers [rows]
/// as given (it filters nothing, like an older server).
class _Wi371Notes extends LocalNotesAccess {
  _Wi371Notes(this.rows) : super(vaultPath: '/vaults/My Vault');

  final List<NoteListItem> rows;
  final calls = <({int limit, String? role})>[];

  @override
  Future<List<NoteListItem>> listNotes({int limit = 200, String? role}) async {
    calls.add((limit: limit, role: role));
    return rows;
  }
}

NoteListItem _wi371Item(String id, String title, int updatedAt, String? role) =>
    NoteListItem(
      id: id,
      title: title,
      snippet: '',
      version: 1,
      updatedAt: updatedAt,
      role: role,
    );

ProviderContainer _wi371Container(_Wi371Notes notes) {
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => _wi371Vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(null),
      vaultAccessProvider.overrideWith(
        (ref) => LocalVaultAccess(vaultPath: _wi371Vault.path, notes: notes),
      ),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

const _vaultPath = '/vaults/My Vault';

NoteListItem _row(String id, String title, String? role) => NoteListItem(
  id: [id].join(),
  title: [title].join(),
  snippet: '',
  version: 1,
  updatedAt: 1764900000000,
  role: role,
);

/// A notes domain that answers [rows] to every `listNotes`, ignoring the
/// role (an older server), and records each call's role.
class _Wi361OldServerNotes extends LocalNotesAccess {
  _Wi361OldServerNotes(this.rows) : super(vaultPath: _vaultPath);

  List<NoteListItem> rows;
  final roles = <String?>[];

  @override
  Future<List<NoteListItem>> listNotes({int limit = 200, String? role}) async {
    roles.add(role);
    return rows;
  }
}

(ProviderContainer, _Wi361OldServerNotes) _rig(List<NoteListItem> rows) {
  final db = FakeVaultDb.v5();
  addTearDown(db.close);
  final notes = _Wi361OldServerNotes(rows);
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => const LocalVaultRef(_vaultPath)),
      vaultDbProvider.overrideWithValue(db),
      memexCliProvider.overrideWithValue(null),
      clockProvider.overrideWithValue(FakeClock()),
      uiStateStoreProvider.overrideWithValue(null),
      vaultAccessProvider.overrideWith(
        (_) => LocalVaultAccess(vaultPath: _vaultPath, db: db, notes: notes),
      ),
    ],
  );
  addTearDown(c.dispose);
  c.listen(mindMapsAsyncProvider, (_, _) {});
  return (c, notes);
}

Future<List<String>> _ids(ProviderContainer c) async => [
  for (final r in (await c.read(mindMapsAsyncProvider.future)).value) r.id,
];

void main() {
  test('mindMapsAsyncProvider reads role mind-map with limit 200 and keeps only mind-map rows in the access order', () async {
    final notes = _Wi371Notes([
      _wi371Item('m-2', 'Trip to Lisbon', 300, 'mind-map'),
      _wi371Item('t-1', 'Kitchen topic', 250, 'topic'),
      _wi371Item('n-1', 'Loose thought', 200, null),
      _wi371Item('d-1', '2026-11-30', 150, 'daily'),
      _wi371Item('m-1', 'Garden plan', 400, 'mind-map'),
    ]);
    final c = _wi371Container(notes);

    final scoped = await c.read(mindMapsAsyncProvider.future);

    expect(scoped.vault, _wi371Vault);
    expect([for (final n in scoped.value) n.id], ['m-2', 'm-1']);
    expect(notes.calls, [(limit: 200, role: 'mind-map')]);
  });

  test(
    'mindMapsAsyncProvider reads again once per vault revision bump',
    () async {
      final notes = _Wi371Notes([
        _wi371Item('m-1', 'Garden plan', 400, 'mind-map'),
      ]);
      final c = _wi371Container(notes);
      final sub = c.listen(mindMapsAsyncProvider, (_, _) {});
      addTearDown(sub.close);
      await c.read(mindMapsAsyncProvider.future);
      expect(notes.calls, hasLength(1));

      await c.read(mindMapsAsyncProvider.future);
      expect(notes.calls, hasLength(1), reason: 'no read without a bump');

      c.read(vaultRevisionProvider.notifier).state++;
      final scoped = await c.read(mindMapsAsyncProvider.future);

      expect(notes.calls, hasLength(2));
      expect([for (final n in scoped.value) n.id], ['m-1']);
    },
  );

  test(
    'mindMapsAsyncProvider reads again for the vault it is switched to',
    () async {
      final notes = _Wi371Notes([
        _wi371Item('m-1', 'Garden plan', 400, 'mind-map'),
      ]);
      final c = _wi371Container(notes);
      final sub = c.listen(mindMapsAsyncProvider, (_, _) {});
      addTearDown(sub.close);
      final first = await c.read(mindMapsAsyncProvider.future);
      expect(first.vault, _wi371Vault);
      expect(notes.calls, hasLength(1));

      const other = LocalVaultRef('/vaults/Other Vault');
      c.read(currentVaultProvider.notifier).state = other;
      final second = await c.read(mindMapsAsyncProvider.future);

      expect(notes.calls, hasLength(2), reason: 'read again after the switch');
      expect(second.vault, other, reason: 'stamped with the new vault');
    },
  );

  test(
    'mindMapsAsyncProvider answers no maps while no vault access is open',
    () async {
      final c = ProviderContainer(
        overrides: [
          currentVaultProvider.overrideWith((_) => _wi371Vault),
          vaultDbProvider.overrideWithValue(null),
          memexCliProvider.overrideWithValue(null),
          vaultAccessProvider.overrideWith((_) => null),
        ],
      );
      addTearDown(c.dispose);

      final scoped = await c.read(mindMapsAsyncProvider.future);

      expect(scoped.vault, _wi371Vault);
      expect(scoped.value, isEmpty);
    },
  );

  test('mindMapsAsyncProvider reads listNotes with role mind-map and drops rows whose role is null or topic', () async {
    final (c, notes) = _rig([
      _row('m1', 'Trip to Lisbon', 'mind-map'),
      _row('n1', 'Packing list', null),
      _row('t1', 'Travel', 'topic'),
      _row('d1', '2026-12-05', 'daily'),
      _row('m2', 'Garden plan', 'mind-map'),
    ]);

    expect(await _ids(c), ['m1', 'm2'], reason: 'newest first, maps only');
    expect(notes.roles, ['mind-map']);
    final scoped = await c.read(mindMapsAsyncProvider.future);
    expect(scoped.vault, const LocalVaultRef(_vaultPath));
    expect(
      [for (final r in scoped.value) r.title],
      ['Trip to Lisbon', 'Garden plan'],
    );
  });

  test('mindMapsAsyncProvider reads again on a vault revision bump', () async {
    final (c, notes) = _rig([_row('m1', 'Trip to Lisbon', 'mind-map')]);
    expect(await _ids(c), ['m1']);

    notes.rows = [
      _row('m3', 'Q1 product launch', 'mind-map'),
      _row('m1', 'Trip to Lisbon', 'mind-map'),
      _row('n2', 'Reading notes', null),
    ];
    c.read(vaultRevisionProvider.notifier).state++;

    expect(await _ids(c), ['m3', 'm1']);
    expect(notes.roles, ['mind-map', 'mind-map'], reason: 'one read each');
  });
}
