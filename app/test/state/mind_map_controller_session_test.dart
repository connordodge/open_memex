// WI #358 (A4, Spec #349 R26-R28, R53; D9, D10): the edit session against
// the rest of the controller. Commands run while a new node is being edited
// (their paths are those of the document shown before the session ends), a
// session that outlasts the save debounce, the edited node followed through a
// change from elsewhere, one undo right after an empty add, and an empty new
// node whose session ends while the editor shows another note. Invented note
// text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/mind_map_controller_rig.dart';

/// Every controller state of [e]'s map from now on.
List<MindMapControllerState> _record(Wi358Map e) {
  final states = <MindMapControllerState>[];
  e.c.listen<MindMapControllerState>(
    mindMapControllerProvider(wi358MapId),
    (_, next) => states.add(next),
  );
  return states;
}

void main() {
  group('a command while a new node is being edited (R27, R28)', () {
    test('Delete of the new empty node removes it and nothing else', () async {
      final e = await wi358Map();
      e.map.select([0]);
      e.map.run(const AddSiblingBelow([0]));
      expect(e.ms.editing!.path, [1]);
      expect(wi358NodeAt(e.ms.doc, [1]).text, '');
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Eat');

      e.map.run(const Delete([1]));

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Stay']);
      expect(wi358NodeAt(e.ms.doc, [1, 0]).text, 'Market');
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.undoLabel, isNull);
      await e.fireDebounce();
      expect(e.stored(wi358MapId).contentMd, wi358Body);
    });

    test('AddChild of the new empty node does nothing more once the node is removed', () async {
      final e = await wi358Map();
      e.map.run(const AddSiblingBelow([0]));

      e.map.run(const AddChild([1]));

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse);
    });

    test('a command on a node before the new node keeps its path', () async {
      final e = await wi358Map();
      e.map.run(const AddSiblingBelow([0]));

      e.map.run(const ToggleTask([0]));

      expect(e.ms.doc.toBody(), wi358BodyWith('- See\n', '- [ ] See\n'));
      expect(e.ms.undoLabel, 'Make “See” a task');
      expect(e.ms.editing, isNull);
    });

    test(
      'a command on a node after the new node is carried to its new path',
      () async {
        final e = await wi358Map();
        e.map.run(const AddSiblingBelow([0]));
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Eat');

        e.map.run(const ToggleTask([2]));

        expect(e.ms.doc.toBody(), wi358BodyWith('- Eat\n', '- [ ] Eat\n'));
        expect(e.ms.undoLabel, 'Make “Eat” a task');
        expect(e.ms.selection, [1]);
      },
    );

    test('a command on a child of a node after the new node is carried to its new path', () async {
      final e = await wi358Map();
      e.map.run(const AddSiblingBelow([0]));
      expect(wi358NodeAt(e.ms.doc, [2, 0]).text, 'Market');

      e.map.run(const ToggleTask([2, 0]));

      expect(
        e.ms.doc.toBody(),
        wi358BodyWith('  - Market\n', '  - [ ] Market\n'),
      );
      expect(e.ms.undoLabel, 'Make “Market” a task');
    });

    test(
      'a command on a child of a node before the new node keeps its path',
      () async {
        final e = await wi358Map();
        e.map.run(const AddSiblingBelow([1]));
        expect(wi358NodeAt(e.ms.doc, [2]).text, '');

        e.map.run(const ToggleTask([1, 0]));

        expect(
          e.ms.doc.toBody(),
          wi358BodyWith('  - Market\n', '  - [ ] Market\n'),
        );
        expect(e.ms.undoLabel, 'Make “Market” a task');
      },
    );

    test(
      'a move to a sibling slot counts the new node before it is removed',
      () async {
        final e = await wi358Map();
        e.map.run(const AddSiblingBelow([0]));
        expect(wi358NodeAt(e.ms.doc, [3]).text, 'Stay');

        // Before Eat, which is slot 2 while the new node is still there.
        e.map.run(const MoveTo([3], [], 2));

        expect(wi358MainTexts(e.ms.doc), ['See', 'Stay', 'Eat']);
        expect(e.ms.undoLabel, 'Move “Stay”');
      },
    );

    test(
      'a move into a node after the new node is carried to the new path',
      () async {
        final e = await wi358Map();
        e.map.run(const AddSiblingBelow([0]));

        e.map.run(const MoveInto([3], [2]));

        expect(wi358MainTexts(e.ms.doc), ['See', 'Eat']);
        expect(wi358NodeAt(e.ms.doc, [1]).children.map((n) => n.text), [
          'Market',
          'Stay',
        ]);
      },
    );

    test('a command on the new parent of AddParent does nothing more once it is removed', () async {
      final e = await wi358Map();
      e.map.run(const AddParent([1, 0]));
      expect(e.ms.editing!.path, [1, 0]);

      e.map.run(const ToggleTask([1, 0]));

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse);
    });

    test('a command on the child of a removed new parent is carried back to the child', () async {
      final e = await wi358Map();
      e.map.run(const AddParent([1, 0]));
      expect(wi358NodeAt(e.ms.doc, [1, 0, 0]).text, 'Market');

      e.map.run(const ToggleTask([1, 0, 0]));

      expect(
        e.ms.doc.toBody(),
        wi358BodyWith('  - Market\n', '  - [ ] Market\n'),
      );
      expect(e.ms.undoLabel, 'Make “Market” a task');
    });

    test(
      'a command on a sibling after a removed new parent is carried back',
      () async {
        final e = await wi358Map();
        e.map.run(const AddParent([0, 0]));
        expect(wi358NodeAt(e.ms.doc, [0, 0, 0]).text, 'Castle');
        expect(wi358NodeAt(e.ms.doc, [0, 1]).text, 'Tram 28');

        e.map.run(const ToggleTask([0, 1]));

        expect(
          e.ms.doc.toBody(),
          wi358BodyWith('  - Tram 28\n', '  - [ ] Tram 28\n'),
        );
        expect(e.ms.undoLabel, 'Make “Tram 28” a task');
      },
    );

    test(
      'a command on a node outside the new parent subtree keeps its path',
      () async {
        final e = await wi358Map();
        e.map.run(const AddParent([0, 0]));

        e.map.run(const ToggleTask([2]));

        expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- [ ] Stay\n'));
        expect(e.ms.undoLabel, 'Make “Stay” a task');
      },
    );

    test('a command on an edited existing node ends its session first and keeps the text', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');

      e.map.run(const ToggleTask([2]));

      expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- [ ] Hotel\n'));
      expect(e.ms.undoLabel, 'Make “Hotel” a task');
      e.map.undo();
      expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- Hotel\n'));
      e.map.undo();
      expect(e.ms.doc.toBody(), wi358Body);
    });

    test('a command on the edited node after a rename from elsewhere hits that node', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      expect(
        await e.external(body: wi358BodyWith('- Stay\n', '- Camp\n')),
        isTrue,
      );

      e.map.run(const ToggleTask([2]));

      expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- [ ] Camp\n'));
      expect(e.ms.undoLabel, 'Make “Camp” a task');
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, isNot('Make “Stay” a task'));
    });

    test('a command on another node after a change from elsewhere is carried by its text', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      expect(
        await e.external(body: wi358BodyWith('- Eat\n', '- Walk\n- Eat\n')),
        isTrue,
      );

      // Eat is [1] in the document the map still shows, [2] after.
      e.map.run(const ToggleTask([1]));

      expect(
        e.ms.doc.toBody(),
        wi358BodyWith('- Eat\n', '- Walk\n- [ ] Eat\n'),
      );
      expect(e.ms.undoLabel, 'Make “Eat” a task');
    });

    test('a command on a child of a renamed node after a change from elsewhere is carried by its position', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      expect(
        await e.external(body: wi358BodyWith('- Eat\n', '- Food\n')),
        isTrue,
      );

      e.map.run(const ToggleTask([1, 0]));

      expect(e.ms.undoLabel, 'Make “Market” a task');
      expect(
        e.ms.doc.toBody(),
        wi358BodyWith('- Eat\n  - Market\n', '- Food\n  - [ ] Market\n'),
      );
    });

    test('a command on the edited new node after a change from elsewhere does nothing more', () async {
      final e = await wi358Map();
      e.map.run(const AddSiblingBelow([0]));
      await e.fireDebounce();
      final walk = '${e.ms.doc.toBody()}- Walk\n';
      expect(await e.external(body: walk), isTrue);

      e.map.run(const Delete([1]));

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), '$wi358Body- Walk\n');
      expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Stay', 'Walk']);
    });

    test('a command on a node after the new node after a change from elsewhere is carried by its text', () async {
      final e = await wi358Map();
      e.map.run(const AddSiblingBelow([0]));
      await e.fireDebounce();
      final walk = '${e.ms.doc.toBody()}- Walk\n';
      expect(await e.external(body: walk), isTrue);

      e.map.run(const ToggleTask([2]));

      expect(
        e.ms.doc.toBody(),
        '${wi358BodyWith('- Eat\n', '- [ ] Eat\n')}- Walk\n',
      );
      expect(e.ms.undoLabel, 'Make “Eat” a task');
    });

    test('a command on the child of a new parent after a change from elsewhere is carried to the child', () async {
      final e = await wi358Map();
      e.map.run(const AddParent([1, 0]));
      await e.fireDebounce();
      final walk = '${e.ms.doc.toBody()}- Walk\n';
      expect(await e.external(body: walk), isTrue);

      e.map.run(const ToggleTask([1, 0, 0]));

      expect(
        e.ms.doc.toBody(),
        '${wi358BodyWith('  - Market\n', '  - [ ] Market\n')}- Walk\n',
      );
      expect(e.ms.undoLabel, 'Make “Market” a task');
    });
  });

  group('a session that outlasts the save debounce (AC9, AC17)', () {
    test('the own save landing during an edit session keeps one undo step and the earlier history', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');
      await e.fireDebounce();
      expect(e.updates, hasLength(1));
      expect(await e.editor.serverChanged(wi358MapId), isFalse);
      await pumpEventQueue();
      e.map.updateEditText('Hotels');
      expect(e.state.externalRevision, 0);

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Edit “Hotels”');
      expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- Hotels\n'));
      e.map.undo();
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
      expect(e.ms.undoLabel, 'Fold “See”');
      e.map.undo();
      expect(e.ms.viewState.collapsed, isEmpty);
      expect(e.ms.canUndo, isFalse);
    });

    test(
      'the own save landing during a new node session gives one Add node step',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([1]));
        e.map.select([0]);
        e.map.run(const AddChild([0]));
        e.map.updateEditText('Walk');
        final states = _record(e);
        await e.fireDebounce();
        expect(await e.editor.serverChanged(wi358MapId), isFalse);
        await pumpEventQueue();
        expect(e.state.externalRevision, 0);

        e.map.endEdit();

        expect(e.ms.undoLabel, 'Add node');
        expect(wi358NodeAt(e.ms.doc, [0, 2]).text, 'Walk');
        expect(e.ms.selection, [0, 2]);
        expect(
          states.where((s) => !s.canUndo),
          isEmpty,
          reason: 'history never cleared',
        );
        e.map.undo();
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.undoLabel, 'Fold “Eat”');
      },
    );
  });

  group('typing after a change from elsewhere (R53)', () {
    test(
      'typing survives the rename of an ancestor of the edited node',
      () async {
        final e = await wi358Map();
        e.map.select([0, 0]);
        e.map.startEdit();
        expect(
          await e.external(body: wi358BodyWith('- See\n', '- Sights\n')),
          isTrue,
        );

        e.map.updateEditText('Palace');
        e.map.endEdit();
        await e.fireDebounce();

        final want = wi358BodyWith(
          '- See\n  - Castle\n',
          '- Sights\n  - Palace\n',
        );
        expect(e.ms.doc.toBody(), want);
        expect(e.state.contentMd, want);
        expect(e.stored(wi358MapId).contentMd, want);
        expect(e.ms.selection, [0, 0]);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('typing survives the rename of the edited node itself', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      expect(
        await e.external(body: wi358BodyWith('- Stay\n', '- Camp\n')),
        isTrue,
      );

      e.map.updateEditText('Hotel');
      e.map.endEdit();
      await e.fireDebounce();

      final want = wi358BodyWith('- Stay\n', '- Hotel\n');
      expect(e.state.contentMd, want);
      expect(e.stored(wi358MapId).contentMd, want);
      expect(e.ms.doc.toBody(), want);
      expect(e.ms.selection, [2]);
    });

    test(
      'typing follows the edited node when a node is added before it',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();
        expect(
          await e.external(body: wi358BodyWith('- See\n', '- Walk\n- See\n')),
          isTrue,
        );

        e.map.updateEditText('Hotel');
        e.map.endEdit();

        final want = wi358BodyWith(
          '- See\n',
          '- Walk\n- See\n',
        ).replaceFirst('- Stay\n', '- Hotel\n');
        expect(e.ms.doc.toBody(), want);
        expect(e.state.contentMd, want);
        expect(e.ms.selection, [3]);
      },
    );

    test(
      'typing twice across two changes from elsewhere keeps following the node',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();
        await e.external(body: wi358BodyWith('- Stay\n', '- Camp\n'));
        e.map.updateEditText('Hotel');
        await e.fireDebounce();
        final hotel = wi358BodyWith('- Stay\n', '- Hotel\n');
        expect(e.stored(wi358MapId).contentMd, hotel);

        await e.external(body: '- Walk\n$hotel');
        e.map.updateEditText('Hostel');
        e.map.endEdit();

        final want = '- Walk\n${wi358BodyWith('- Stay\n', '- Hostel\n')}';
        expect(e.ms.doc.toBody(), want);
        expect(e.state.contentMd, want);
        expect(e.ms.selection, [3]);
      },
    );

    test('typing finds the edited node by its text when its ancestor was renamed and a sibling added', () async {
      final e = await wi358Map();
      e.map.select([0, 1]);
      e.map.startEdit();
      const renamed =
          '- Sights\n'
          '  - Castle\n'
          '  - Gate\n'
          '  - Tram 28\n'
          '- Eat\n'
          '  - Market\n'
          '- Stay\n';
      expect(await e.external(body: renamed), isTrue);

      e.map.updateEditText('Bus');
      e.map.endEdit();

      final want = renamed.replaceFirst('Tram 28', 'Bus');
      expect(e.ms.doc.toBody(), want);
      expect(e.state.contentMd, want);
      expect(e.ms.selection, [0, 2]);
    });

    test('typing after the edited node is deleted elsewhere and a sibling added leaves the other nodes alone', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      const swapped =
          '- Walk\n'
          '- See\n'
          '  - Castle\n'
          '  - Tram 28\n'
          '- Eat\n'
          '  - Market\n';
      expect(await e.external(body: swapped), isTrue);

      e.map.updateEditText('Hotel');
      e.map.endEdit();
      await e.fireDebounce();

      expect(e.ms.doc.toBody(), swapped);
      expect(e.state.contentMd, swapped);
      expect(e.stored(wi358MapId).contentMd, swapped);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.editing, isNull);
    });

    test('typing in a branch whose edited node is deleted elsewhere and another added leaves the other children alone', () async {
      final e = await wi358Map();
      e.map.select([0, 1]);
      e.map.startEdit();
      const swapped =
          '- See\n'
          '  - Gate\n'
          '  - Castle\n'
          '- Eat\n'
          '  - Market\n'
          '- Stay\n';
      expect(await e.external(body: swapped), isTrue);

      e.map.updateEditText('Bus');
      e.map.endEdit();
      await e.fireDebounce();

      expect(e.ms.doc.toBody(), swapped);
      expect(e.state.contentMd, swapped);
      expect(e.stored(wi358MapId).contentMd, swapped);
      expect(e.ms.canUndo, isFalse);
    });

    test('typing into a node whose branch another device deleted leaves that change as it is', () async {
      final e = await wi358Map();
      e.map.select([1, 0]);
      e.map.startEdit();
      const gone = '- See\n  - Castle\n  - Tram 28\n- Stay\n';
      expect(await e.external(body: gone), isTrue);

      e.map.updateEditText('Mall');
      e.map.endEdit();

      expect(e.ms.doc.toBody(), gone);
      expect(e.state.contentMd, gone);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.editing, isNull);
    });

    test('a new empty node is removed when its parent was renamed from elsewhere and the child count is the same', () async {
      final e = await wi358Map();
      e.map.select([1]);
      e.map.run(const AddChild([1]));
      expect(e.ms.editing!.path, [1, 1]);
      await e.fireDebounce();
      final food = e.ms.doc.toBody().replaceFirst('- Eat\n', '- Food\n');
      expect(await e.external(body: food), isTrue);

      e.map.endEdit();

      final want = wi358BodyWith('- Eat\n', '- Food\n');
      expect(e.ms.doc.toBody(), want);
      expect(e.state.contentMd, want);
    });
  });

  group('undo right after an empty add (R28)', () {
    test(
      'one undo after adding an empty child removes only the new node',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([1]));
        e.map.select([0]);
        e.map.run(const AddChild([0]));

        e.map.undo();

        expect(e.ms.editing, isNull);
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.viewState.collapsed, [
          ['Eat'],
        ]);
        expect(e.ms.canUndo, isTrue);
        expect(e.ms.undoLabel, 'Fold “Eat”');
        expect(e.ms.canRedo, isFalse);
        e.map.undo();
        expect(e.ms.viewState.collapsed, isEmpty);
      },
    );

    test(
      'one undo after adding an empty parent removes only the new parent',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        e.map.run(const AddParent([1, 0]));

        e.map.undo();

        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.viewState.collapsed, [
          ['See'],
        ]);
        expect(e.ms.undoLabel, 'Fold “See”');
      },
    );

    test(
      'one undo after adding a node and typing undoes that add only',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([1]));
        e.map.run(const AddChild([0]));
        e.map.updateEditText('Walk');

        e.map.undo();

        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.viewState.collapsed, [
          ['Eat'],
        ]);
        expect(e.ms.undoLabel, 'Fold “Eat”');
        expect(e.ms.canRedo, isTrue);
        expect(e.ms.redoLabel, 'Add node');
      },
    );

    test('one undo ends an edit of an existing node and undoes it', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');

      e.map.undo();

      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.redoLabel, 'Edit “Hotel”');
    });
  });

  group('a new empty node left while the editor shows another note (R28)', () {
    test('it is removed from the stored map when the map is shown again and no step is added', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([1]));
      e.map.select([0]);
      e.map.run(const AddChild([0]));
      await e.showTab(const NoteTab(wi358OtherId));
      expect(e.stored(wi358MapId).contentMd, isNot(wi358Body));
      e.map.endEdit();
      expect(e.ms.editing, isNull);

      await e.showTab(const NoteTab(wi358MapId));
      await e.fireDebounce();

      expect(e.stored(wi358MapId).contentMd, wi358Body);
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.selection, [0]);
      expect(e.ms.undoLabel, 'Fold “Eat”');
    });

    test('a new empty parent is removed when the map is shown again and its child stays', () async {
      final e = await wi358Map();
      e.map.select([1, 0]);
      e.map.run(const AddParent([1, 0]));
      await e.showTab(const NoteTab(wi358OtherId));
      e.map.endEdit();

      await e.showTab(const NoteTab(wi358MapId));
      await e.fireDebounce();

      expect(e.stored(wi358MapId).contentMd, wi358Body);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(wi358NodeAt(e.ms.doc, [1, 0]).text, 'Market');
      expect(e.ms.canUndo, isFalse);
    });

    test('a node given text stays when the map is shown again', () async {
      final e = await wi358Map();
      e.map.run(const AddChild([0]));
      e.map.updateEditText('Walk');
      await e.showTab(const NoteTab(wi358OtherId));
      e.map.endEdit();

      await e.showTab(const NoteTab(wi358MapId));
      await e.fireDebounce();

      expect(wi358NodeAt(e.ms.doc, [0, 2]).text, 'Walk');
      expect(e.stored(wi358MapId).contentMd, contains('Walk'));
    });

    test('a change from elsewhere made while away is applied and the empty node is still removed', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([1]));
      e.map.run(const AddChild([0]));
      await e.showTab(const NoteTab(wi358OtherId));
      final away = e.stored(wi358MapId).contentMd;
      e.map.endEdit();
      e.storedChange(body: '$away- Walk\n');

      await e.showTab(const NoteTab(wi358MapId));
      await e.fireDebounce();

      final want = '$wi358Body- Walk\n';
      expect(e.stored(wi358MapId).contentMd, want);
      expect(e.ms.doc.toBody(), want);
      expect(e.ms.canUndo, isFalse);
    });

    test('the session ending while the map is still shown leaves no orphan to remove later', () async {
      final e = await wi358Map();
      e.map.run(const AddChild([0]));
      e.map.endEdit();
      await e.showTab(const NoteTab(wi358OtherId));
      await e.showTab(const NoteTab(wi358MapId));
      e.map.run(const AddChild([0]));
      e.map.updateEditText('Walk');
      e.map.endEdit();
      await e.fireDebounce();

      expect(wi358NodeAt(e.ms.doc, [0, 2]).text, 'Walk');
      expect(e.stored(wi358MapId).contentMd, contains('Walk'));
    });
  });

  // Every command that names a node is carried across the end of a new-node
  // session exactly as if it had been run on the document without that node:
  // `at` builds the command with the paths of the document before the
  // session (the new node at [1], so Eat is [2]) and `plain` with the paths
  // of the document after it (Eat is [1]).
  const taskBody =
      '- See\n'
      '  - Castle\n'
      '  - Tram 28\n'
      '- [ ] Eat\n'
      '  - Market\n'
      '- Stay\n';
  final carried =
      <
        (String, String, MindMapCommand Function(List<int> Function(List<int>)))
      >[
        ('SetText', wi358Body, (p) => SetText(p([1]), 'Dine')),
        ('AddChild', wi358Body, (p) => AddChild(p([1]))),
        ('AddSiblingBelow', wi358Body, (p) => AddSiblingBelow(p([1]))),
        ('AddSiblingAbove', wi358Body, (p) => AddSiblingAbove(p([1]))),
        ('AddParent', wi358Body, (p) => AddParent(p([1, 0]))),
        ('Delete', wi358Body, (p) => Delete(p([1]))),
        ('DeleteKeepChildren', wi358Body, (p) => DeleteKeepChildren(p([1]))),
        ('MoveUp', wi358Body, (p) => MoveUp(p([2]))),
        ('MoveDown', wi358Body, (p) => MoveDown(p([1]))),
        ('Indent', wi358Body, (p) => Indent(p([2]))),
        ('Outdent', wi358Body, (p) => Outdent(p([1, 0]))),
        ('SetSide', wi358Body, (p) => SetSide(p([1]), MindMapSide.left)),
        ('MoveInto', wi358Body, (p) => MoveInto(p([2]), p([1]))),
        ('ToggleFold', wi358Body, (p) => ToggleFold(p([1]))),
        ('FoldSiblings', wi358Body, (p) => FoldSiblings(p([1]))),
        ('ToggleTask', wi358Body, (p) => ToggleTask(p([1]))),
        ('ToggleDone', taskBody, (p) => ToggleDone(p([1]))),
        ('Link', wi358Body, (p) => Link(p([1]), 'Museum')),
        ('TurnIntoNote', wi358Body, (p) => TurnIntoNote(p([1]), 'Museum')),
      ];

  group('every command is carried across the end of a new-node session', () {
    for (final (name, body, make) in carried) {
      for (final elsewhere in [false, true]) {
        final label = elsewhere
            ? '$name after a new node and a change from elsewhere acts as on the map without the new node'
            : '$name after a new node acts as on the map without the new node';
        test(label, () async {
          const walk = '- Walk\n';
          final control = await wi358Map(db: wi358Vault(body: body));
          if (elsewhere) {
            expect(await control.external(body: '$body$walk'), isTrue);
          }
          control.map.run(make((p) => p));
          expect(
            control.ms.canUndo || control.ms.editing != null,
            isTrue,
            reason: '$name changes the control map',
          );

          final e = await wi358Map(db: wi358Vault(body: body));
          e.map.run(const AddSiblingBelow([0]));
          expect(e.ms.editing!.path, [1]);
          if (elsewhere) {
            await e.fireDebounce();
            expect(await e.external(body: '${e.ms.doc.toBody()}$walk'), isTrue);
          }
          // Paths after the new node at [1] move one slot down.
          e.map.run(
            make((p) => p.first >= 1 ? [p.first + 1, ...p.skip(1)] : p),
          );

          expect(e.ms.doc.toBody(), control.ms.doc.toBody());
          expect(e.ms.viewState.toJson(), control.ms.viewState.toJson());
          expect(e.ms.undoLabel, control.ms.undoLabel);
          expect(e.ms.canUndo, control.ms.canUndo);
          expect(e.ms.selection, control.ms.selection);
          expect(e.ms.editing?.path, control.ms.editing?.path);
        });
      }
    }

    for (final elsewhere in [false, true]) {
      test(
        elsewhere
            ? 'MoveTo into a sibling slot after a new node and a change from elsewhere acts as on the map without the new node'
            : 'MoveTo into a sibling slot after a new node acts as on the map without the new node',
        () async {
          const walk = '- Walk\n';
          final control = await wi358Map();
          if (elsewhere) {
            expect(await control.external(body: '$wi358Body$walk'), isTrue);
          }
          control.map.run(const MoveTo([2], [], 1));
          expect(wi358MainTexts(control.ms.doc).take(3), [
            'See',
            'Stay',
            'Eat',
          ]);

          final e = await wi358Map();
          e.map.run(const AddSiblingBelow([0]));
          if (elsewhere) {
            await e.fireDebounce();
            expect(await e.external(body: '${e.ms.doc.toBody()}$walk'), isTrue);
          }
          // Before Eat: slot 2 while the new node is still there.
          e.map.run(const MoveTo([3], [], 2));

          expect(e.ms.doc.toBody(), control.ms.doc.toBody());
          expect(e.ms.undoLabel, control.ms.undoLabel);
        },
      );
    }
  });
}
