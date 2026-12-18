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
    ..seedNote(id: _noteId, title: 'Packing list', content: 'socks\n')
    // The created map: Forward re-checks it exists (TD9).
    ..seedNote(id: _newId, title: 'Trip to Lisbon', content: '');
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

    expect(
      tabs.resolveVirtualMindMap(virtualId: _virtualId(), noteId: _newId),
      isTrue,
      reason: 'a history held the map',
    );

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
    expect(
      tabs.resolveVirtualMindMap(virtualId: _virtualId(9), noteId: _newId),
      isFalse,
      reason: 'no history holds it',
    );
    expect(c.read(tabsProvider).tabs, before.tabs);
    expect(c.read(tabsProvider).activeIndex, before.activeIndex);

    expect(
      tabs.resolveVirtualMindMap(virtualId: _virtualId(), noteId: _newId),
      isTrue,
    );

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

  group('discardVirtualMindMap (Esc after a refused first title, R22)', () {
    test('discardVirtualMindMap on the active tab goes Back to the earlier entry and forgets the map', () async {
      final c = await _launch();
      final tabs = c.read(tabsProvider.notifier);
      tabs.navigate(const NoteTab(_noteId));
      tabs.navigate(VirtualMindMapTab(_virtualId()));
      final arrivals = c.read(tabsProvider).arrivals;

      tabs.discardVirtualMindMap(_virtualId());
      await _settle();

      final state = c.read(tabsProvider);
      expect(state.arrivals, arrivals + 1, reason: 'the tab shows a new page');
      expect(state.activeTab, const NoteTab(_noteId));
      expect(state.tabs, hasLength(1));
      expect(state.canGoForward, isFalse, reason: 'its entry is gone');
      expect(c.read(selectedNoteIdProvider), _noteId);
    });

    test('discardVirtualMindMap closes a tab holding only the map and keeps the other tab active', () async {
      final c = await _launch(
        restored: [PersistedTab(kind: PersistedTab.kindCanvas, id: _canvasId)],
      );
      final tabs = c.read(tabsProvider.notifier);
      tabs.openOrFocus(VirtualMindMapTab(_virtualId()));
      tabs.setActive(1);
      expect(c.read(tabsProvider).activeTab, const CanvasTab(_canvasId));
      expect(c.read(tabsProvider).tabs, hasLength(3));

      tabs.discardVirtualMindMap(_virtualId());

      final state = c.read(tabsProvider);
      expect(state.tabs, hasLength(2), reason: 'the map tab closed');
      expect(state.tabs.whereType<VirtualMindMapTab>(), isEmpty);
      expect(state.activeIndex, 1);
      expect(state.activeTab, const CanvasTab(_canvasId));
    });

    test('discardVirtualMindMap on a background tab steps that tab back and leaves the active tab alone', () async {
      final c = await _launch(
        restored: [PersistedTab(kind: PersistedTab.kindCanvas, id: _canvasId)],
      );
      final tabs = c.read(tabsProvider.notifier);
      tabs.openOrFocus(const NoteTab(_noteId));
      tabs.navigate(VirtualMindMapTab(_virtualId()));
      final held = c.read(tabsProvider).activeIndex;
      tabs.setActive(0);
      expect(c.read(tabsProvider).tabs[held], isA<VirtualMindMapTab>());

      tabs.discardVirtualMindMap(_virtualId());
      await _settle();

      var state = c.read(tabsProvider);
      expect(state.activeIndex, 0, reason: 'the active tab stays');
      expect(state.tabs[held], const NoteTab(_noteId));
      expect(state.tabs.whereType<VirtualMindMapTab>(), isEmpty);
      tabs.setActive(held);
      state = c.read(tabsProvider);
      expect(state.activeTab, const NoteTab(_noteId));
      expect(state.canGoForward, isFalse, reason: 'no entry of the map');
    });

    test('discardVirtualMindMap drops an earlier entry of the map and keeps the current one', () async {
      final c = await _launch();
      final tabs = c.read(tabsProvider.notifier);
      tabs.navigate(VirtualMindMapTab(_virtualId()));
      tabs.navigate(const NoteTab(_noteId));

      tabs.discardVirtualMindMap(_virtualId());
      await _settle();

      final state = c.read(tabsProvider);
      expect(state.activeTab, const NoteTab(_noteId));
      expect(state.canGoForward, isFalse);

      tabs.back();
      await _settle();

      expect(
        c.read(tabsProvider).activeTab,
        isNot(isA<VirtualMindMapTab>()),
        reason: 'the map entry is gone from the history',
      );
    });

    test('discardVirtualMindMap while the tab is Back on the map shows the entry after it', () async {
      final c = await _launch();
      final tabs = c.read(tabsProvider.notifier);
      tabs.navigate(const NoteTab(_noteId));
      tabs.navigate(VirtualMindMapTab(_virtualId()));
      tabs.navigate(const NoteTab(_newId));
      tabs.back();
      await _settle();
      expect(c.read(tabsProvider).activeTab, isA<VirtualMindMapTab>());
      final arrivals = c.read(tabsProvider).arrivals;

      tabs.discardVirtualMindMap(_virtualId());
      await _settle();

      final state = c.read(tabsProvider);
      expect(state.arrivals, arrivals + 1);
      expect(state.activeTab, const NoteTab(_noteId));
      expect(state.canGoForward, isTrue, reason: 'the entry after it stays');
      tabs.forward();
      await _settle();
      expect(c.read(tabsProvider).activeTab, const NoteTab(_newId));
    });

    test('discardVirtualMindMap on the first entry of a tab Back on it keeps the entry after it', () async {
      final c = await _launch();
      final tabs = c.read(tabsProvider.notifier);
      final map = VirtualMindMapTab(_virtualId());
      tabs.openOrFocus(map);
      tabs.navigate(const NoteTab(_noteId));
      tabs.back();
      await _settle();
      expect(c.read(tabsProvider).activeTab, map);
      expect(c.read(tabsProvider).canGoBack, isFalse);

      tabs.discardVirtualMindMap(_virtualId());
      await _settle();

      final state = c.read(tabsProvider);
      expect(state.activeTab, const NoteTab(_noteId));
      expect(state.canGoBack, isFalse);
      expect(state.canGoForward, isFalse);
      expect(state.tabs.whereType<VirtualMindMapTab>(), isEmpty);
    });

    test(
      'discardVirtualMindMap of an id no history holds changes nothing',
      () async {
        final c = await _launch();
        final tabs = c.read(tabsProvider.notifier);
        tabs.navigate(const NoteTab(_noteId));
        tabs.navigate(VirtualMindMapTab(_virtualId()));
        final before = c.read(tabsProvider);

        tabs.discardVirtualMindMap(_virtualId(9));

        final state = c.read(tabsProvider);
        expect(state.tabs, before.tabs);
        expect(state.activeIndex, before.activeIndex);
        expect(state.canGoBack, before.canGoBack);
      },
    );
  });
}
