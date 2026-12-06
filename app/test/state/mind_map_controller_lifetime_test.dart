// WI #358 (A4, Spec #349 R50, L22; D11): the controller's lifetime. One
// controller per map note id, alive while any tab shows the map (a canvas
// tab zoomed into it included) or any `retainMindMap` is held, so its undo
// history survives switching tabs; disposed when none does, which drops the
// history. Returning to the map after the stored note changed (the editor
// reloads it on arrival) counts as an external change.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/mind_map_controller_rig.dart';

/// One stored change of the map made while its tab is not active.
typedef _StoredCase = ({
  String name,
  String? body,
  String? title,
  String? mindMapJson,
});

final List<_StoredCase> _storedCases = [
  (
    name: 'fold switch away let an agent change the stored body and switch back clears history',
    body: '$wi358Body- Walk\n',
    title: null,
    mindMapJson: null,
  ),
  (
    name: 'fold switch away let another device rename the stored map and switch back clears history',
    body: null,
    title: 'Long weekend',
    mindMapJson: null,
  ),
  (
    name: 'fold switch away let another device change the stored mind_map and switch back clears history',
    body: null,
    title: null,
    mindMapJson: '{"collapsed":[["See"],["Eat"]]}',
  ),
];

void main() {
  group('switching tabs (AC20, AC21)', () {
    test('fold switch the active tab to another note and back keeps canUndo and undo unfolds', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));

      await e.showTab(const NoteTab(wi358OtherId));
      expect(e.state.contentMd, wi358OtherBody);
      expect(e.alive, isTrue);
      expect(e.updates, ['updateNote:$wi358MapId@3']);
      await e.showTab(const NoteTab(wi358MapId));

      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Fold “See”');
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
      e.map.undo();
      expect(e.ms.viewState.collapsed, isEmpty);
      await e.fireDebounce();
      expect(e.updates, hasLength(2));
      expect(wi358Meaning(e.storedMindMap), isEmpty);
    });

    test('while the editor shows another note the controller keeps the map and writes nothing into that note', () async {
      final e = await wi358Map();
      e.map.select([1]);
      await e.showTab(const NoteTab(wi358OtherId));
      e.calls.clear();

      expect(e.ms.doc.title, wi358Title);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.selection, [1]);
      e.map.run(const ToggleFold([0]));
      e.map.run(const SetText([2], 'Hostel'));
      await e.fireDebounce();

      expect(e.calls, isEmpty);
      expect(e.state.contentMd, wi358OtherBody);
      expect(e.state.mindMap, isNull);
      expect(e.stored(wi358OtherId).contentMd, wi358OtherBody);
      expect(e.updates, isEmpty);
    });

    test('returning to the map with nothing changed keeps the selection and history', () async {
      final e = await wi358Map();
      e.map.select([1]);
      e.map.run(const ToggleTask([2]));
      e.map.select([1]);
      await e.fireDebounce();

      await e.showTab(const NoteTab(wi358OtherId));
      await e.showTab(const NoteTab(wi358MapId));

      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Make “Stay” a task');
      expect(e.ms.selection, [1]);
    });

    for (final c in _storedCases) {
      test(c.name, () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        await e.showTab(const NoteTab(wi358OtherId));
        expect(e.updates, hasLength(1));

        e.storedChange(
          body: c.body,
          title: c.title,
          mindMapJson: c.mindMapJson,
        );
        await e.showTab(const NoteTab(wi358MapId));

        expect(e.ms.canUndo, isFalse);
        expect(e.ms.undoLabel, isNull);
        expect(e.ms.doc.toBody(), e.stored(wi358MapId).contentMd);
        expect(e.ms.doc.title, e.stored(wi358MapId).title);
        expect(e.ms.viewState.toJson(), wi358Meaning(e.storedMindMap));
        e.map.undo();
        await e.fireDebounce();
        expect(e.updates, hasLength(1), reason: 'undo has nothing to write');
      });
    }
  });

  group('closing the map (AC22)', () {
    test('closing the last tab of the map disposes the controller and reopening gives canUndo false', () async {
      final e = await wi358Map();
      await e.showTab(const NoteTab(wi358OtherId));
      await e.showTab(const NoteTab(wi358MapId));
      e.map.run(const ToggleFold([0]));
      await e.fireDebounce();
      expect(e.ms.canUndo, isTrue);

      await e.closeTab(const NoteTab(wi358MapId));

      expect(e.state.contentMd, wi358OtherBody);
      expect(e.alive, isFalse);

      await e.showTab(const NoteTab(wi358MapId));
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.undoLabel, isNull);
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
    });

    test(
      'a canvas tab zoomed into the map keeps the controller and its history',
      () async {
        final e = await wi358Map(openMapTab: false);
        await e.showTab(
          const CanvasTab(wi358CanvasId, zoomedNoteId: wi358MapId),
        );
        expect(e.state.contentMd, wi358Body);
        e.map.run(const ToggleFold([0]));

        await e.showTab(const NoteTab(wi358OtherId));
        expect(e.alive, isTrue);
        await e.showTab(
          const CanvasTab(wi358CanvasId, zoomedNoteId: wi358MapId),
        );

        expect(e.ms.canUndo, isTrue);
        expect(e.ms.undoLabel, 'Fold “See”');

        await e.showTab(const NoteTab(wi358OtherId));
        await e.closeTab(const CanvasTab(wi358CanvasId));
        expect(e.alive, isFalse);
      },
    );

    test(
      'closing one of two tabs that show the map keeps the controller',
      () async {
        final e = await wi358Map();
        await e.showTab(
          const CanvasTab(wi358CanvasId, zoomedNoteId: wi358MapId),
        );
        e.map.run(const ToggleFold([0]));

        await e.closeTab(const CanvasTab(wi358CanvasId));

        expect(e.c.read(tabsProvider).activeNoteId, wi358MapId);
        expect(e.alive, isTrue);
        expect(e.ms.canUndo, isTrue);
      },
    );

    test('closing a tab of another note keeps the controller', () async {
      final e = await wi358Map();
      await e.showTab(const NoteTab(wi358OtherId));
      await e.showTab(const NoteTab(wi358MapId));
      e.map.run(const ToggleFold([0]));

      await e.closeTab(const NoteTab(wi358OtherId));

      expect(e.alive, isTrue);
      expect(e.ms.canUndo, isTrue);
    });
  });

  group('retainMindMap (AC25)', () {
    test('a held retain keeps the controller and its history with no tab showing the map and releasing the last retain disposes it', () async {
      final e = await wi358Map(openMapTab: false);
      final retains = e.c.read(mindMapRetainsProvider.notifier);
      // The phone: no tab, the editor shows the map.
      e.open(wi358MapId);
      final releaseA = retains.retainMindMap(wi358MapId);
      final releaseB = retains.retainMindMap(wi358MapId);
      e.map.run(const ToggleFold([0]));
      await pumpEventQueue();
      expect(e.alive, isTrue);
      expect(e.ms.canUndo, isTrue);

      releaseA();
      await pumpEventQueue();
      expect(e.alive, isTrue);
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Fold “See”');

      releaseB();
      await pumpEventQueue();
      expect(e.alive, isFalse);

      final again = retains.retainMindMap(wi358MapId);
      expect(e.ms.canUndo, isFalse);
      again();
    });

    test(
      'releasing a retain while a tab shows the map keeps the controller',
      () async {
        final e = await wi358Map();
        final release = e.c
            .read(mindMapRetainsProvider.notifier)
            .retainMindMap(wi358MapId);
        e.map.run(const ToggleFold([0]));

        release();
        await pumpEventQueue();

        expect(e.alive, isTrue);
        expect(e.ms.canUndo, isTrue);
      },
    );

    test('a retain of another map keeps only that map', () async {
      final e = await wi358Map(openMapTab: false);
      final retains = e.c.read(mindMapRetainsProvider.notifier);
      e.open(wi358MapId);
      final release = retains.retainMindMap(wi358OtherId);
      final mine = retains.retainMindMap(wi358MapId);
      e.map.run(const ToggleFold([0]));
      await pumpEventQueue();
      expect(e.alive, isTrue);
      expect(e.ms.canUndo, isTrue);

      mine();
      await pumpEventQueue();

      expect(e.alive, isFalse);
      release();
    });
  });
}
