// WI #371 (C1) / #361 (A7), Spec #349 TD8, D5, D8: `mindMapsAsyncProvider`
// reads the open vault's notes with role `mind-map` (limit 200), keeps only
// the rows whose role is `mind-map` even when the access answers others (an
// older server ignores `?role=`), keeps the access's order, and reads again
// on a vault revision bump. The notes double extends the local domain class
// (D21).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/mind_map_list.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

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
}
