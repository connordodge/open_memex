// WI #261 (B4, D9): the virtual Today seam `virtualTodayResolvedProvider`.
// On the desktop its default hands the resolution to
// `tabsProvider.notifier.resolveVirtualToday(date:, noteId:)`, exactly the
// call editor_controller.dart made before the seam: the virtual Today tab
// turns into the daily note's tab and the note is selected. The existing
// editor_controller tests pin the rest of the desktop path unedited.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/fake_vault_db.dart';

const _wi261Note = '01M6B4SEAM0000000000000A05';
const _wi261Date = '2026-10-03';

/// The desktop tabs over a temp local vault with no daily notes, at
/// FakeClock 2026-10-03 09:00: the launch shows the virtual Today tab.
Future<ProviderContainer> _wi261Launch() async {
  final dir = await Directory.systemTemp.createTemp('wi261_seam');
  final db = FakeVaultDb.v5();
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => LocalVaultRef(dir.path)),
      vaultDbProvider.overrideWithValue(db),
      memexCliProvider.overrideWithValue(null),
      clockProvider.overrideWithValue(FakeClock()),
    ],
  );
  addTearDown(() async {
    final store = c.read(tabsProvider.notifier).store;
    c.dispose();
    await store.flush();
    db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  c.read(tabsProvider);
  await Future<void>.delayed(Duration.zero);
  return c;
}

void main() {
  group('AC6 desktop default', () {
    test('the default virtualTodayResolvedProvider resolves the virtual Today tab through tabsProvider', () async {
      final c = await _wi261Launch();
      expect(
        c.read(tabsProvider).tabs,
        contains(const VirtualTodayTab(_wi261Date)),
        reason: 'the launch shows the virtual Today tab',
      );

      c.read(virtualTodayResolvedProvider)(
        date: _wi261Date,
        noteId: _wi261Note,
      );

      final tabs = c.read(tabsProvider);
      expect(tabs.tabs, contains(const NoteTab(_wi261Note)));
      expect(tabs.tabs, isNot(contains(const VirtualTodayTab(_wi261Date))));
      expect(c.read(selectedNoteIdProvider), _wi261Note);
    });
  });
}
