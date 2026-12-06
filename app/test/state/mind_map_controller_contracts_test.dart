// WI #358 (A4, Spec #349 TD10, R26–R28, R48, R50, R53): the controller's
// documented contracts that no AC test pins. Step labels of every verb and
// state (R48), the selection and edit-session guards, a session that ends
// before another command, an edit that changes nothing, a session left open
// while the editor shows another note, a new empty node removed while a
// change from elsewhere is pending, the tab source of the keep-alive and
// the retain's release.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/mind_map_controller_rig.dart';

/// One label case: [act] on a fresh map leaves [label] as the undo label.
typedef _Wi358LabelCase = ({
  String name,
  void Function(Wi358Map e) act,
  String label,
});

final List<_Wi358LabelCase> _wi358LabelCases = [
  (
    name: 'the undo label of a switch back to the right side names the main branch',
    act: (e) => e.map
      ..run(const SetSide([1], MindMapSide.left))
      ..run(const SetSide([1], MindMapSide.right)),
    label: 'Switch “Eat” to the right side',
  ),
  (
    name: 'the undo label of taking a task back names the node',
    act: (e) => e.map
      ..run(const ToggleTask([2]))
      ..run(const ToggleTask([2])),
    label: 'Remove task from “Stay”',
  ),
  (
    name: 'the undo label of reopening a done task names the node',
    act: (e) => e.map
      ..run(const ToggleTask([2]))
      ..run(const ToggleDone([2]))
      ..run(const ToggleDone([2])),
    label: 'Reopen “Stay”',
  ),
  (
    name: 'the undo label of folding the siblings names the node',
    act: (e) => e.map.run(const FoldSiblings([0])),
    label: 'Fold “See”',
  ),
  (
    name: 'the undo label of a move up names the moved node',
    act: (e) => e.map.run(const MoveUp([1])),
    label: 'Move “Eat”',
  ),
  (
    name: 'the undo label of a move into names the moved node',
    act: (e) => e.map.run(const MoveInto([2], [0])),
    label: 'Move “Stay”',
  ),
  (
    name: 'the undo label of an add sibling below is Add node',
    act: (e) => e.map
      ..run(const AddSiblingBelow([1]))
      ..updateEditText('Drink')
      ..endEdit(),
    label: 'Add node',
  ),
  (
    name: 'the undo label of an add sibling above is Add node',
    act: (e) => e.map
      ..run(const AddSiblingAbove([1]))
      ..updateEditText('Drink')
      ..endEdit(),
    label: 'Add node',
  ),
  (
    name: 'the undo label of an add main branch is Add node',
    act: (e) => e.map
      ..run(const AddMainBranch())
      ..updateEditText('Walk')
      ..endEdit(),
    label: 'Add node',
  ),
  (
    name: 'the undo label of an add parent is Add node',
    act: (e) => e.map
      ..run(const AddParent([1, 0]))
      ..updateEditText('Stalls')
      ..endEdit(),
    label: 'Add node',
  ),
  (
    name: 'the undo label of a task toggle on a linked node names the displayed text',
    act: (e) => e.map
      ..run(const Link([2], 'Hotel list'))
      ..run(const ToggleTask([2])),
    label: 'Make “Stay” a task',
  ),
  (
    name: 'the undo label of a fold of a linked node names the displayed text',
    act: (e) => e.map
      ..run(const Link([0], 'Sights list'))
      ..run(const ToggleFold([0])),
    label: 'Fold “See”',
  ),
  (
    name:
        'the undo label of a delete of a linked node names the displayed text',
    act: (e) => e.map
      ..run(const Link([2], 'Hotel list'))
      ..run(const Delete([2])),
    label: 'Delete “Stay”',
  ),
  (
    name: 'the undo label of an edit of a linked node names the displayed text after it',
    act: (e) => e.map
      ..run(const Link([2], 'Hotel list'))
      ..run(const SetText([2], 'Hostel')),
    label: 'Edit “Hostel”',
  ),
];

void main() {
  group('step labels of every verb and state (R48)', () {
    for (final c in _wi358LabelCases) {
      test(c.name, () async {
        final e = await wi358Map();

        c.act(e);

        expect(e.ms.undoLabel, c.label);
        expect(e.ms.editing, isNull);
      });
    }

    test(
      'a linked node shows its label in the step and not the markup',
      () async {
        final e = await wi358Map();
        e.map.run(const Link([2], 'Hotel list'));

        expect(wi358NodeAt(e.ms.doc, [2]).text, contains('['));
        expect(e.ms.undoLabel, 'Link “Stay”');
        e.map.run(const ToggleTask([2]));
        expect(e.ms.undoLabel, isNot(contains('[')));
      },
    );
  });

  group('selection (R25)', () {
    test('select with a path that has no node changes nothing and an open edit session stays open', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      expect(e.ms.editing, isNotNull);

      e.map.select([9]);
      e.map.select([0, 5]);
      e.map.select([-1]);

      expect(e.ms.selection, [2]);
      expect(e.ms.editing, isNotNull);
      expect(e.ms.editing!.path, [2]);
    });

    test('selectTextPath with no such node clears the selection', () async {
      final e = await wi358Map();
      e.map.select([2]);

      e.map.selectTextPath(['See', 'Moat']);

      expect(e.ms.selection, isNull);
      e.map.select([2]);
      e.map.selectTextPath(['Moat']);
      expect(e.ms.selection, isNull);
    });

    test('SetLayout keeps the selection by text path', () async {
      final e = await wi358Map();
      e.map.select([1, 0]);

      e.map.run(const SetLayout(MindMapLayoutStyle.right));

      expect(e.ms.selection, [1, 0]);
      expect(e.ms.undoLabel, 'Layout “Right”');
      e.map.run(const SetLayout(MindMapLayoutStyle.balanced));
      expect(e.ms.selection, [1, 0]);
    });

    test('SetLayout with nothing selected selects nothing', () async {
      final e = await wi358Map();

      e.map.run(const SetLayout(MindMapLayoutStyle.right));

      expect(e.ms.selection, isNull);
    });
  });

  group('the edit session guards (R26)', () {
    test(
      'startEdit does nothing on the central node and with no selection',
      () async {
        final e = await wi358Map();

        e.map.select([]);
        e.map.startEdit();
        expect(e.ms.editing, isNull);
        e.map.startEdit(replaceWith: 'Renamed');
        expect(e.ms.editing, isNull);

        e.map.clearSelection();
        e.map.startEdit(replaceWith: 'Renamed');
        expect(e.ms.editing, isNull);
        expect(e.calls, isEmpty);
        expect(e.ms.doc.title, wi358Title);
        expect(e.ms.doc.toBody(), wi358Body);
      },
    );

    test('startEdit while a session is open changes nothing', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');
      e.map.select([1]);

      e.map.startEdit(replaceWith: 'Dinner');

      expect(e.ms.editing!.path, [2]);
      expect(e.ms.editing!.text, 'Hotel');
      expect(wi358NodeAt(e.ms.doc, [1]).text, 'Eat');
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Hotel');
    });

    test('updateEditText with no session writes nothing', () async {
      final e = await wi358Map();
      e.map.select([2]);

      e.map.updateEditText('Hotel');

      expect(e.calls, isEmpty);
      expect(e.ms.doc.toBody(), wi358Body);
    });

    test(
      'updateEditText with the text the node already has writes nothing',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();

        e.map.updateEditText('Stay');

        expect(e.calls, isEmpty);
        expect(e.ms.editing!.text, 'Stay');
      },
    );

    test('endEdit with no session changes nothing', () async {
      final e = await wi358Map();
      e.map.select([2]);

      e.map.endEdit();

      expect(e.ms.selection, [2]);
      expect(e.ms.canUndo, isFalse);
      expect(e.calls, isEmpty);
    });

    test(
      'a session that ends with the text it began with adds no undo step',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();
        e.map.endEdit();
        expect(e.ms.canUndo, isFalse);

        e.map.startEdit();
        e.map.updateEditText('Stayed');
        e.map.updateEditText('Stay');
        e.map.endEdit();

        expect(e.ms.canUndo, isFalse);
        expect(e.ms.undoLabel, isNull);
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.selection, [2]);
      },
    );

    test('a session left open while the editor shows another note writes nothing into that note', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');
      await e.showTab(const NoteTab(wi358OtherId));
      e.calls.clear();

      e.map.endEdit();
      await e.fireDebounce();

      expect(e.ms.editing, isNull);
      expect(e.calls, isEmpty);
      expect(e.state.contentMd, wi358OtherBody);
      expect(e.ms.canUndo, isFalse);
      expect(e.stored(wi358OtherId).contentMd, wi358OtherBody);
    });

    test('a new empty node left open while the editor shows another note writes nothing into that note', () async {
      final e = await wi358Map();
      e.map.run(const AddChild([0]));
      await e.showTab(const NoteTab(wi358OtherId));
      e.calls.clear();

      e.map.endEdit();
      await e.fireDebounce();

      expect(e.ms.editing, isNull);
      expect(e.calls, isEmpty);
      expect(e.state.contentMd, wi358OtherBody);
      expect(e.stored(wi358OtherId).contentMd, wi358OtherBody);
    });
  });

  group('a session ends before another command (R27)', () {
    test(
      'run ends an open edit session first and keeps its text as one step',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();
        e.map.updateEditText('Hostel');

        e.map.run(const ToggleFold([0]));

        expect(e.ms.editing, isNull);
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Hostel');
        expect(e.ms.undoLabel, 'Fold “See”');
        e.map.undo();
        expect(e.ms.undoLabel, 'Edit “Hostel”');
        expect(e.ms.viewState.collapsed, isEmpty);
        e.map.undo();
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('undo ends an open edit session first and undoes it', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hostel');

      e.map.undo();

      expect(e.ms.editing, isNull);
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isTrue);
      expect(e.ms.redoLabel, 'Edit “Hostel”');
    });

    test('redo ends an open edit session first and keeps its text', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hostel');

      e.map.redo();

      expect(e.ms.editing, isNull);
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Hostel');
      expect(e.ms.undoLabel, 'Edit “Hostel”');
      expect(e.ms.canRedo, isFalse);
    });
  });

  group('a change from elsewhere during a session (R53)', () {
    test('a new empty node is removed from the live body when editing ends and the change from elsewhere stays', () async {
      final e = await wi358Map();
      e.map.select([0]);
      e.map.run(const AddChild([0]));
      expect(e.ms.editing!.path, [0, 2]);
      await e.fireDebounce();
      final live = e.ms.doc.toBody();
      expect(live, isNot(wi358Body));
      final walk = '$live- Walk\n';

      expect(await e.external(body: walk), isTrue);
      expect(e.state.externalRevision, 1);
      expect(e.ms.doc.toBody(), live, reason: 'held back until endEdit');
      e.calls.clear();

      e.map.endEdit();
      await e.fireDebounce();

      final want = '$wi358Body- Walk\n';
      expect(e.calls, ['content']);
      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), want);
      expect(e.state.contentMd, want);
      expect(e.stored(wi358MapId).contentMd, want);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isFalse);
      expect(e.ms.selection, [0], reason: 'See, as before the add');
    });

    test('a new empty parent is removed from the live body when editing ends and its child stays', () async {
      final e = await wi358Map();
      e.map.select([1, 0]);
      e.map.run(const AddParent([1, 0]));
      await e.fireDebounce();
      final walk = '${e.ms.doc.toBody()}- Walk\n';

      expect(await e.external(body: walk), isTrue);
      e.map.endEdit();
      await e.fireDebounce();

      final want = '$wi358Body- Walk\n';
      expect(e.ms.doc.toBody(), want);
      expect(e.state.contentMd, want);
      expect(e.stored(wi358MapId).contentMd, want);
      expect(wi358NodeAt(e.ms.doc, [1, 0]).text, 'Market');
      expect(e.ms.canUndo, isFalse);
    });

    test('typing after the node was removed from elsewhere writes nothing and the change stays', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      final removed = wi358BodyWith('- Stay\n', '');
      await e.external(body: removed);
      e.calls.clear();

      e.map.updateEditText('Hostel');
      e.map.endEdit();
      await e.fireDebounce();

      expect(e.calls, isEmpty);
      expect(e.state.contentMd, removed);
      expect(e.ms.doc.toBody(), removed);
      expect(e.ms.selection, isNull);
    });

    test('a new empty node whose parent was renamed from elsewhere is removed when editing ends', () async {
      final e = await wi358Map();
      e.map.run(const AddChild([0]));
      await e.fireDebounce();
      final sights = e.ms.doc.toBody().replaceFirst('- See\n', '- Sights\n');
      expect(await e.external(body: sights), isTrue);
      expect(e.state.externalRevision, 1);
      e.calls.clear();

      e.map.endEdit();
      await e.fireDebounce();

      final want = wi358Body.replaceFirst('- See\n', '- Sights\n');
      expect(e.calls, ['content']);
      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), want);
      expect(e.state.contentMd, want);
      expect(e.stored(wi358MapId).contentMd, want);
      expect(wi358NodeAt(e.ms.doc, []).children.first.text, 'Sights');
      expect(wi358NodeAt(e.ms.doc, [0]).children, hasLength(2));
      expect(e.ms.canUndo, isFalse);
    });
  });

  group('a change typed outside the map (R50)', () {
    test('text typed in Text view re-parses and clears the history', () async {
      final e = await wi358Map();
      e.map.run(const ToggleTask([2]));
      e.map.select([1]);
      final typed = '$wi358Body- Walk\n';

      e.editor.onContentChanged(typed);

      expect(e.ms.doc.toBody(), typed);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isFalse);
      expect(e.ms.selection, [1]);
    });

    test('a title typed in Text view renames the central node and clears the history', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));

      e.editor.onTitleChanged('Long weekend');

      expect(e.ms.doc.central.text, 'Long weekend');
      expect(e.ms.canUndo, isFalse);
    });

    test(
      'a view state written outside the map shows and clears the history',
      () async {
        final e = await wi358Map();
        e.map.run(const SetText([2], 'Hostel'));

        e.editor.onViewStateChanged({
          'collapsed': [
            ['Eat'],
          ],
        });

        expect(e.ms.viewState.collapsed, [
          ['Eat'],
        ]);
        expect(e.ms.canUndo, isFalse);
      },
    );
  });

  group('commands while the editor shows another note (D10)', () {
    test('undo and redo while the editor shows another note change nothing and keep the step', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.undo();
      e.map.run(const ToggleTask([2]));
      e.map.undo();
      expect(e.ms.canRedo, isTrue);
      await e.showTab(const NoteTab(wi358OtherId));
      e.calls.clear();

      e.map.undo();
      e.map.redo();
      await e.fireDebounce();

      expect(e.calls, isEmpty);
      expect(e.state.contentMd, wi358OtherBody);
      expect(e.ms.canRedo, isTrue);
      expect(e.ms.redoLabel, 'Make “Stay” a task');

      await e.showTab(const NoteTab(wi358MapId));
      e.map.redo();
      expect(e.ms.doc.toBody(), isNot(wi358Body));
    });

    test('typing while the editor shows another note writes nothing', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      await e.showTab(const NoteTab(wi358OtherId));
      e.calls.clear();

      e.map.updateEditText('Hostel');

      expect(e.calls, isEmpty);
      expect(e.ms.editing!.text, 'Stay');
      expect(e.state.contentMd, wi358OtherBody);
    });
  });

  group('a controller made before the editor shows the map (D9)', () {
    test(
      'the controller follows the editor when it first shows the map',
      () async {
        final e = await wi358Map(openMapTab: false);
        expect(e.ms.doc.toBody(), '');
        expect(e.ms.selection, isNull);

        e.open(wi358MapId);

        expect(e.ms.doc.title, wi358Title);
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('commands before the editor shows the map write nothing', () async {
      final e = await wi358Map(openMapTab: false);

      e.map.run(const SetText([2], 'Hostel'));
      e.map.undo();

      expect(e.calls, isEmpty);
      expect(e.ms.canUndo, isFalse);
    });
  });

  group('the tab source and the retain (R50)', () {
    test(
      'the tab source lists the note tabs and the zoomed canvas tabs only',
      () async {
        final e = await wi358Map();
        expect(e.c.read(mindMapTabNoteIdsProvider), {wi358MapId});

        await e.showTab(const NoteTab(wi358OtherId));
        expect(e.c.read(mindMapTabNoteIdsProvider), {wi358MapId, wi358OtherId});

        await e.closeTab(const NoteTab(wi358MapId));
        expect(e.c.read(mindMapTabNoteIdsProvider), {wi358OtherId});

        await e.showTab(const CanvasTab(wi358CanvasId));
        expect(e.c.read(mindMapTabNoteIdsProvider), {
          wi358OtherId,
        }, reason: 'a canvas tab that is not zoomed shows no note');

        await e.showTab(
          const CanvasTab(wi358CanvasId, zoomedNoteId: wi358MapId),
        );
        expect(e.c.read(mindMapTabNoteIdsProvider), {wi358OtherId, wi358MapId});
      },
    );

    test(
      'on the phone the tab source is empty and tabsProvider is never built',
      () {
        final c = ProviderContainer(
          overrides: [
            appPlatformProvider.overrideWithValue(AppPlatform.ios),
            tabsProvider.overrideWith((_) => throw StateError('tabs built')),
          ],
        );
        addTearDown(c.dispose);

        expect(c.read(mindMapTabNoteIdsProvider), isEmpty);
      },
    );

    test('releasing a retain twice releases it once', () async {
      final e = await wi358Map(openMapTab: false);
      final retains = e.c.read(mindMapRetainsProvider.notifier);
      e.open(wi358MapId);
      final first = retains.retainMindMap(wi358MapId);
      final second = retains.retainMindMap(wi358MapId);
      e.map.run(const ToggleFold([0]));

      first();
      first();
      await pumpEventQueue();

      expect(e.alive, isTrue);
      expect(e.ms.canUndo, isTrue);
      expect(e.c.read(mindMapRetainsProvider), {wi358MapId: 1});

      second();
      await pumpEventQueue();
      expect(e.alive, isFalse);
      expect(e.c.read(mindMapRetainsProvider), isEmpty);
    });

    test(
      'a retain released after the container is gone does nothing',
      () async {
        final c = ProviderContainer();
        final release = c
            .read(mindMapRetainsProvider.notifier)
            .retainMindMap(wi358MapId);
        c.dispose();

        release();
      },
    );
  });
}
