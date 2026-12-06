// WI #358 (A4, Spec #349 TD10, R48; D10, D11): the map's snapshot undo.
// Each changing command is one step holding (body, `mind_map`, selection
// text path); undo and redo restore a snapshot through the same two editor
// writes, so the result is one save, and restore the selection. The
// history keeps 200 steps. Step labels are `<verb> “<node text>”`.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import '../support/mind_map_controller_rig.dart';

/// One AC7 case: select [select], run [command]; the editor calls the run
/// and the undo make.
typedef _UndoCase = ({
  String name,
  List<int> select,
  MindMapCommand command,
  List<String> runCalls,
  List<String> undoCalls,
});

final List<_UndoCase> _undoCases = [
  (
    name: 'undo after a fold restores the body mind_map and selection with one save and redo reapplies it',
    select: [1],
    command: const ToggleFold([0]),
    runCalls: ['view'],
    undoCalls: ['view'],
  ),
  (
    name: 'undo after a move restores the body mind_map and selection with one save and redo reapplies it',
    select: [0],
    command: const MoveDown([0]),
    runCalls: ['content'],
    undoCalls: ['content'],
  ),
  (
    name: 'undo after a task toggle restores the body mind_map and selection with one save and redo reapplies it',
    select: [0, 1],
    command: const ToggleTask([2]),
    runCalls: ['content'],
    undoCalls: ['content'],
  ),
  (
    name: 'undo after a side switch restores the body mind_map and selection with one save and redo reapplies it',
    select: [1, 0],
    command: const SetSide([1], MindMapSide.left),
    runCalls: ['view'],
    undoCalls: ['view'],
  ),
  (
    name: 'undo after a layout change restores the body mind_map and selection with one save and redo reapplies it',
    select: [0, 1],
    command: const SetLayout(MindMapLayoutStyle.right),
    runCalls: ['view'],
    undoCalls: ['view'],
  ),
];

/// One AC14 case: [act] on a fresh map leaves [label] as the undo label.
typedef _LabelCase = ({
  String name,
  void Function(Wi358Map e) act,
  String label,
});

final List<_LabelCase> _labelCases = [
  (
    name: 'the undo label of a fold names the folded node',
    act: (e) => e.map.run(const ToggleFold([0])),
    label: 'Fold “See”',
  ),
  (
    name: 'the undo label of an unfold names the unfolded node',
    act: (e) => e.map
      ..run(const ToggleFold([1]))
      ..run(const ToggleFold([1])),
    label: 'Unfold “Eat”',
  ),
  (
    name: 'the undo label of an edit names the node text the edit left',
    act: (e) => e.map
      ..select([2])
      ..startEdit()
      ..updateEditText('Hotel')
      ..endEdit(),
    label: 'Edit “Hotel”',
  ),
  (
    name: 'the undo label of a SetText command names the new text',
    act: (e) => e.map.run(const SetText([2], 'Hostel')),
    label: 'Edit “Hostel”',
  ),
  (
    name: 'the undo label of an add is Add node whatever text the new node was given',
    act: (e) => e.map
      ..select([0])
      ..run(const AddChild([0]))
      ..updateEditText('Museum')
      ..endEdit(),
    label: 'Add node',
  ),
  (
    name: 'the undo label of a delete names the deleted node',
    act: (e) => e.map.run(const Delete([1])),
    label: 'Delete “Eat”',
  ),
  (
    name: 'the undo label of a delete that keeps the children names the deleted node',
    act: (e) => e.map.run(const DeleteKeepChildren([1])),
    label: 'Delete “Eat”',
  ),
  (
    name: 'the undo label of a move down names the moved node',
    act: (e) => e.map.run(const MoveDown([0])),
    label: 'Move “See”',
  ),
  (
    name: 'the undo label of a drop move names the moved node',
    act: (e) => e.map.run(const MoveTo([1, 0], [0], 2)),
    label: 'Move “Market”',
  ),
  (
    name: 'the undo label of an indent names the indented node',
    act: (e) => e.map.run(const Indent([1])),
    label: 'Indent “Eat”',
  ),
  (
    name: 'the undo label of an outdent names the outdented node',
    act: (e) => e.map.run(const Outdent([1, 0])),
    label: 'Outdent “Market”',
  ),
  (
    name: 'the undo label of a side switch names the main branch',
    act: (e) => e.map.run(const SetSide([1], MindMapSide.left)),
    label: 'Switch “Eat” to the left side',
  ),
  (
    name: 'the undo label of a task toggle names the node',
    act: (e) => e.map.run(const ToggleTask([2])),
    label: 'Make “Stay” a task',
  ),
  (
    name: 'the undo label of a completion names the node',
    act: (e) => e.map
      ..run(const ToggleTask([2]))
      ..run(const ToggleDone([2])),
    label: 'Complete “Stay”',
  ),
  (
    name: 'the undo label of a link names the node text before the link',
    act: (e) => e.map.run(const Link([2], 'Hotel list')),
    label: 'Link “Stay”',
  ),
  (
    name: 'the undo label of turn into note names the node text before it',
    act: (e) => e.map.run(const TurnIntoNote([2], 'Stay')),
    label: 'Turn “Stay” into a note',
  ),
  (
    name: 'the undo label of a layout change names the new style',
    act: (e) => e.map.run(const SetLayout(MindMapLayoutStyle.right)),
    label: 'Layout “Right”',
  ),
  (
    name:
        'the undo label of a change back to Balanced names the Balanced style',
    act: (e) => e.map
      ..run(const SetLayout(MindMapLayoutStyle.right))
      ..run(const SetLayout(MindMapLayoutStyle.balanced)),
    label: 'Layout “Balanced”',
  ),
];

void main() {
  group('undo and redo per kind (AC7)', () {
    for (final c in _undoCases) {
      test(c.name, () async {
        final e = await wi358Map();
        e.map.select(c.select);
        final body0 = e.state.contentMd;
        final map0 = wi358Meaning(e.state.mindMap);
        final selected0 = wi358NodeAt(e.ms.doc, c.select).textPath;

        e.map.run(c.command);
        await e.fireDebounce();
        expect(e.calls, c.runCalls);
        expect(e.updates, hasLength(1));
        final body1 = e.state.contentMd;
        final map1 = wi358Meaning(e.state.mindMap);
        final selection1 = e.ms.selection;
        expect(
          body1 != body0 || map1.toString() != map0.toString(),
          isTrue,
          reason: 'the command changed something',
        );
        expect(e.ms.canUndo, isTrue);
        expect(e.ms.canRedo, isFalse);

        e.calls.clear();
        e.map.undo();

        expect(e.calls, c.undoCalls);
        expect(e.state.contentMd, body0);
        expect(wi358Meaning(e.state.mindMap), map0);
        expect(e.ms.doc.toBody(), body0);
        expect(e.ms.viewState.toJson(), map0);
        expect(e.ms.selection, isNotNull);
        expect(wi358NodeAt(e.ms.doc, e.ms.selection!).textPath, selected0);
        expect(e.ms.canUndo, isFalse);
        expect(e.ms.canRedo, isTrue);
        await e.fireDebounce();
        expect(e.updates, hasLength(2), reason: 'the undo is one save');
        expect(e.stored(wi358MapId).contentMd, body0);
        expect(wi358Meaning(e.storedMindMap), map0);

        e.calls.clear();
        e.map.redo();

        expect(e.calls, c.undoCalls);
        expect(e.state.contentMd, body1);
        expect(wi358Meaning(e.state.mindMap), map1);
        expect(e.ms.doc.toBody(), body1);
        expect(e.ms.selection, selection1);
        expect(e.ms.canUndo, isTrue);
        expect(e.ms.canRedo, isFalse);
        await e.fireDebounce();
        expect(e.updates, hasLength(3), reason: 'the redo is one save');
        expect(e.stored(wi358MapId).contentMd, body1);
        expect(wi358Meaning(e.storedMindMap), map1);
      });
    }

    test(
      'the selected node follows a move and undo selects it at its old place',
      () async {
        final e = await wi358Map();
        e.map.select([0]);

        e.map.run(const MoveDown([0]));
        expect(wi358MainTexts(e.ms.doc), ['Eat', 'See', 'Stay']);
        expect(e.ms.selection, [1]);

        e.map.undo();
        expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Stay']);
        expect(e.ms.selection, [0]);

        e.map.redo();
        expect(e.ms.selection, [1]);
      },
    );

    test('undo restores no selection when nothing was selected', () async {
      final e = await wi358Map();
      e.map.run(const ToggleTask([2]));
      e.map.select([1]);

      e.map.undo();

      expect(e.ms.selection, isNull);
      expect(e.ms.doc.toBody(), wi358Body);
    });

    test(
      'undo and redo of a fold and a rename restore both parts in one save',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        e.map.run(const SetText([0], 'Sights'));
        await e.fireDebounce();
        expect(e.updates, hasLength(1));
        e.calls.clear();

        e.map.undo();
        expect(e.calls, ['content', 'view']);
        expect(e.state.contentMd, wi358Body);
        expect(e.state.mindMap, {
          'collapsed': [
            ['See'],
          ],
        });
        await e.fireDebounce();
        expect(e.updates, hasLength(2));
        expect(e.notes.updateBodies.last, wi358Body);
        expect(e.notes.updateMindMaps.last, {
          'collapsed': [
            ['See'],
          ],
        });

        e.map.undo();
        expect(e.ms.viewState.collapsed, isEmpty);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('a new command after an undo clears redo', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.undo();
      expect(e.ms.canRedo, isTrue);

      e.map.run(const ToggleTask([2]));

      expect(e.ms.canRedo, isFalse);
      expect(e.ms.redoLabel, isNull);
      e.map.redo();
      expect(e.ms.viewState.collapsed, isEmpty);
      expect(e.ms.undoLabel, 'Make “Stay” a task');
    });

    test(
      'undo and redo with an empty history change nothing and write nothing',
      () async {
        final e = await wi358Map();

        e.map.undo();
        e.map.redo();
        await e.fireDebounce();

        expect(e.calls, isEmpty);
        expect(e.updates, isEmpty);
        expect(e.ms.doc.toBody(), wi358Body);
      },
    );

    test(
      'undo and redo write through the editor and never reload the note',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        e.map.run(const MoveUp([2]));
        e.map.undo();
        e.map.undo();
        e.map.redo();
        await e.fireDebounce();

        expect(e.editor.loads, hasLength(e.rigLoads));
        expect(e.calls, ['view', 'content', 'content', 'view', 'view']);
        expect(e.ms.viewState.collapsed, [
          ['See'],
        ]);
        expect(e.ms.doc.toBody(), wi358Body);
      },
    );
  });

  group('the 200 step cap (AC8)', () {
    test('after 201 changing commands 200 undos change state and the 201st does nothing', () async {
      final e = await wi358Map();
      for (var i = 1; i <= 201; i++) {
        e.map.run(SetText([2], 'Stay $i'));
      }
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay 201');

      for (var k = 1; k <= 200; k++) {
        expect(e.ms.canUndo, isTrue, reason: 'before undo $k');
        e.map.undo();
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay ${201 - k}');
      }
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.undoLabel, isNull);

      e.map.undo();
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay 1');
      expect(e.state.contentMd, wi358BodyWith('- Stay\n', '- Stay 1\n'));
    });

    test(
      'after exactly 200 changing commands all 200 undos change state',
      () async {
        final e = await wi358Map();
        for (var i = 1; i <= 200; i++) {
          e.map.run(SetText([2], 'Stay $i'));
        }

        for (var k = 1; k <= 199; k++) {
          e.map.undo();
        }
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay 1');
        expect(e.ms.canUndo, isTrue);

        e.map.undo();
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
        expect(e.ms.canUndo, isFalse);
        expect(e.ms.doc.toBody(), wi358Body);
      },
    );

    test(
      'redo after undoing to the cap reapplies all 200 kept steps',
      () async {
        final e = await wi358Map();
        for (var i = 1; i <= 201; i++) {
          e.map.run(SetText([2], 'Stay $i'));
        }
        for (var k = 1; k <= 201; k++) {
          e.map.undo();
        }
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay 1');

        for (var k = 1; k <= 200; k++) {
          expect(e.ms.canRedo, isTrue, reason: 'before redo $k');
          e.map.redo();
        }
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay 201');
        expect(e.ms.canRedo, isFalse);
      },
    );
  });

  group('step labels (AC14)', () {
    for (final c in _labelCases) {
      test(c.name, () async {
        final e = await wi358Map();
        expect(e.ms.undoLabel, isNull);

        c.act(e);

        expect(e.ms.undoLabel, c.label);
        expect(e.ms.redoLabel, isNull);
      });
    }

    test('after an undo the redo label names the undone step and the undo label the step before it', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.run(const ToggleTask([2]));
      expect(e.ms.undoLabel, 'Make “Stay” a task');

      e.map.undo();
      expect(e.ms.undoLabel, 'Fold “See”');
      expect(e.ms.redoLabel, 'Make “Stay” a task');

      e.map.undo();
      expect(e.ms.undoLabel, isNull);
      expect(e.ms.redoLabel, 'Fold “See”');

      e.map.redo();
      expect(e.ms.undoLabel, 'Fold “See”');
      expect(e.ms.redoLabel, 'Make “Stay” a task');
    });
  });
}
