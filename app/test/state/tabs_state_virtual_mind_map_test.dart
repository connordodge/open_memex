// WI #361 (A7, Spec #349 R21, TD7): the virtual new-map tab in the tabs
// notifier. `VirtualMindMapTab` (a NoteTab) is never written to
// `ui_state.json` (as the virtual Today tab, D26), counts as existing when
// Back or Forward lands on it (no read), and `resolveVirtualMindMap`
// rewrites every history entry of it to the created note, as
// `resolveVirtualToday` does.
//
// Seams: the real `tabsProvider` over a temp vault's `ui_state.json`, a
// FakeVaultDb (the vault access reads it), a FakeClock at 2026-10-03 09:00
// (the launch adds the virtual Today tab first).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/fake_vault_db.dart';

const _noteId = '01J9NNNNNNNNNNNNNNNNNNN361';
const _newId = '01J9NEWMAP0000000000000361';
const _canvasId = '01J9CCCCCCCCCCCCCCCCCCC361';

/// A virtual map's id, built at run time.
String _virtualId([int n = 1]) => ['virtual-mind-map:', '$n'].join();

Future<ProviderContainer> _launch({
  List<PersistedTab> restored = const [],
}) async {
  final dir = await Directory.systemTemp.createTemp('virtual_map_tabs');
  final db = FakeVaultDb.v5()
    ..seedNote(id: _noteId, title: 'Packing list', content: 'socks\n');
  if (restored.isNotEmpty) {
    final seed = UiStateStore(vaultPath: dir.path);
    await seed.write(
      UiState(tabs: restored, activeTabIndex: 0, canvasViewports: const {}),
    );
    await seed.flush();
  }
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

Future<Map<String, dynamic>> _persisted(ProviderContainer c) async {
  final store = c.read(tabsProvider.notifier).store;
  await store.flush();
  final f = File('${store.vaultPath}/.memex/ui_state.json');
  return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
}

/// Lets `targetExists` answer and a gone entry be skipped.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('a virtual mind map tab is never written to ui_state and the active index moves onto the remaining tabs', () async {
    final c = await _launch(
      restored: [PersistedTab(kind: PersistedTab.kindCanvas, id: _canvasId)],
    );
    final tabs = c.read(tabsProvider.notifier);
    final map = VirtualMindMapTab(_virtualId());

    tabs.openOrFocus(map);

    expect(c.read(tabsProvider).activeTab, map);
    expect(c.read(tabsProvider).tabs, hasLength(3));
    final json = await _persisted(c);
    expect(json['tabs'], [
      {'kind': 'canvas', 'id': _canvasId},
    ]);
    expect(json['active_tab_index'], 0);
    expect(jsonEncode(json), isNot(contains(_virtualId())));
  });

  test(
    'Back onto a virtual mind map entry keeps it as an existing target',
    () async {
      final c = await _launch();
      final tabs = c.read(tabsProvider.notifier);
      final map = VirtualMindMapTab(_virtualId());
      tabs.navigate(map);
      tabs.navigate(const NoteTab(_noteId));

      tabs.back();
      await _settle();

      expect(c.read(tabsProvider).activeTab, map, reason: 'not skipped');
      expect(c.read(tabsProvider).canGoForward, isTrue);
    },
  );

  test('resolveVirtualMindMap rewrites every history entry of the virtual map to the new note and persists it', () async {
    final c = await _launch();
    final tabs = c.read(tabsProvider.notifier);
    final map = VirtualMindMapTab(_virtualId());
    tabs.navigate(const NoteTab(_noteId));
    tabs.navigate(map);
    expect(c.read(tabsProvider).activeTab, map);

    tabs.resolveVirtualMindMap(virtualId: _virtualId(), noteId: _newId);

    var state = c.read(tabsProvider);
    expect(state.activeTab, const NoteTab(_newId));
    expect(state.activeTab, isNot(isA<VirtualMindMapTab>()));
    expect(state.tabs, hasLength(1));
    expect(c.read(selectedNoteIdProvider), _newId);
    final json = await _persisted(c);
    expect(json['tabs'], [
      {'kind': 'note', 'id': _newId},
    ]);

    tabs.back();
    await _settle();
    expect(c.read(tabsProvider).activeTab, const NoteTab(_noteId));
    tabs.forward();
    await _settle();
    state = c.read(tabsProvider);
    expect(state.activeTab, const NoteTab(_newId));
    expect(state.activeTab, isNot(isA<VirtualMindMapTab>()));
  });

  test('resolveVirtualMindMap keeps another active tab active and resolves only that virtual map', () async {
    final c = await _launch(
      restored: [PersistedTab(kind: PersistedTab.kindCanvas, id: _canvasId)],
    );
    final tabs = c.read(tabsProvider.notifier);
    final first = VirtualMindMapTab(_virtualId());
    final second = VirtualMindMapTab(_virtualId(2));
    tabs.openOrFocus(first);
    tabs.openOrFocus(second);
    tabs.setActive(1);
    final before = c.read(tabsProvider);

    // An id no history holds changes nothing.
    tabs.resolveVirtualMindMap(virtualId: _virtualId(9), noteId: _newId);
    expect(c.read(tabsProvider).tabs, before.tabs);
    expect(c.read(tabsProvider).activeIndex, before.activeIndex);

    tabs.resolveVirtualMindMap(virtualId: _virtualId(), noteId: _newId);

    final state = c.read(tabsProvider);
    expect(state.activeIndex, 1);
    expect(state.activeTab, const CanvasTab(_canvasId));
    expect(state.tabs[2], const NoteTab(_newId));
    expect(state.tabs[2], isNot(isA<VirtualMindMapTab>()));
    expect(state.tabs[3], second, reason: 'the other virtual map stays');
    expect(state.tabs[3], isA<VirtualMindMapTab>());
    final json = await _persisted(c);
    expect(json['tabs'], [
      {'kind': 'canvas', 'id': _canvasId},
      {'kind': 'note', 'id': _newId},
    ]);
  });
}
