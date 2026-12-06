// WI #358 (A4, Spec #349 R26–R28, TD10, L21): the edit session. Each text
// change runs SetText through the editor (its debounce saves it as Text
// view does); a whole session is one undo step. Return and Esc end editing
// and keep the text with the node still selected. A new node still empty
// when editing ends is removed (a new parent keeping its children), and the
// add and the removal leave the history as it was; an existing node edited
// to empty stays.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import '../support/mind_map_controller_rig.dart';

/// One add command on a fresh map: the new node's index path.
typedef _AddCase = ({String name, MindMapCommand command, List<int> added});

final List<_AddCase> _addCases = [
  (
    name: 'an AddChild left empty is removed with no undo step',
    command: const AddChild([0]),
    added: [0, 2],
  ),
  (
    name: 'an AddSiblingBelow left empty is removed with no undo step',
    command: const AddSiblingBelow([1]),
    added: [2],
  ),
  (
    name: 'an AddSiblingAbove left empty is removed with no undo step',
    command: const AddSiblingAbove([1]),
    added: [1],
  ),
  (
    name: 'an AddMainBranch left empty is removed with no undo step',
    command: const AddMainBranch(),
    added: [3],
  ),
];

void main() {
  group('one session is one step (AC9)', () {
    test('startEdit three updateEditText calls and endEdit make one undo step and undo restores the text from before the edit', () async {
      final e = await wi358Map();
      e.map.select([2]);

      e.map.startEdit();
      expect(e.ms.editing, isNotNull);
      expect(e.ms.editing!.path, [2]);
      expect(e.ms.editing!.text, 'Stay');
      expect(e.ms.editing!.isNew, isFalse);
      expect(e.calls, isEmpty, reason: 'starting an edit writes nothing');

      e.map.updateEditText('H');
      e.map.updateEditText('Ho');
      expect(e.state.contentMd, wi358BodyWith('- Stay\n', '- Ho\n'));
      expect(e.ms.editing!.text, 'Ho');
      e.map.updateEditText('Hotel');
      expect(e.calls, ['content', 'content', 'content']);

      e.map.endEdit();
      expect(e.ms.editing, isNull);
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Hotel');
      expect(e.ms.canUndo, isTrue);
      await e.fireDebounce();
      expect(e.updates, hasLength(1));
      expect(
        e.notes.updateBodies.single,
        wi358BodyWith('- Stay\n', '- Hotel\n'),
      );

      e.map.undo();

      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isTrue);
      e.map.redo();
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Hotel');
    });

    test('ending an edit keeps the text and the node stays selected', () async {
      final e = await wi358Map();
      e.map.select([0, 1]);
      e.map.startEdit();
      e.map.updateEditText('Tram 15');

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(e.ms.selection, [0, 1]);
      expect(wi358NodeAt(e.ms.doc, [0, 1]).text, 'Tram 15');
      expect(
        e.state.contentMd,
        wi358BodyWith('  - Tram 28\n', '  - Tram 15\n'),
      );
    });

    test(
      'an edit session after a fold is a second step on top of it',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        e.map.select([2]);
        e.map.startEdit();
        e.map.updateEditText('Hostel');
        e.map.updateEditText('Hostels');
        e.map.endEdit();

        e.map.undo();
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
        expect(e.ms.viewState.collapsed, [
          ['See'],
        ]);
        expect(e.ms.canUndo, isTrue);
        expect(e.ms.undoLabel, 'Fold “See”');

        e.map.undo();
        expect(e.ms.viewState.collapsed, isEmpty);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('an edit session that changes nothing adds no step', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Stay');
      e.map.endEdit();

      expect(e.ms.canUndo, isFalse);
      expect(e.ms.doc.toBody(), wi358Body);
    });

    test('startEdit with nothing selected starts no session', () async {
      final e = await wi358Map();

      e.map.startEdit(replaceWith: 'x');

      expect(e.ms.editing, isNull);
      expect(e.calls, isEmpty);
      expect(e.ms.doc.toBody(), wi358Body);
    });
  });

  group('typing replaces the text (AC10)', () {
    test('startEdit with replaceWith x makes the node text x and after endEdit one undo restores the original text', () async {
      final e = await wi358Map();
      e.map.select([2]);

      e.map.startEdit(replaceWith: 'x');

      expect(wi358NodeAt(e.ms.doc, [2]).text, 'x');
      expect(e.ms.editing!.text, 'x');
      expect(e.ms.editing!.path, [2]);
      expect(e.ms.editing!.isNew, isFalse);
      expect(e.state.contentMd, wi358BodyWith('- Stay\n', '- x\n'));
      expect(e.calls, ['content']);

      e.map.updateEditText('xy');
      e.map.endEdit();
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'xy');

      e.map.undo();

      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.canUndo, isFalse);
    });
  });

  group('a new node left empty (AC11, AC12)', () {
    test('AddChild then endEdit with empty text removes the new node and canUndo and the next undo are as before the add', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([1]));
      expect(e.ms.undoLabel, 'Fold “Eat”');
      e.map.select([0]);

      e.map.run(const AddChild([0]));

      expect(e.ms.editing, isNotNull);
      expect(e.ms.editing!.isNew, isTrue);
      expect(e.ms.editing!.path, [0, 2]);
      expect(e.ms.editing!.text, '');
      expect(e.ms.selection, [0, 2]);
      expect(wi358NodeAt(e.ms.doc, [0]).children, hasLength(3));

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.state.contentMd, wi358Body);
      expect(wi358NodeAt(e.ms.doc, [0]).children, hasLength(2));
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.canRedo, isFalse);
      expect(e.ms.undoLabel, 'Fold “Eat”');

      e.map.undo();

      expect(e.ms.viewState.collapsed, isEmpty);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse);
      await e.fireDebounce();
      expect(e.stored(wi358MapId).contentMd, wi358Body);
    });

    for (final c in _addCases) {
      test(c.name, () async {
        final e = await wi358Map();

        e.map.run(c.command);
        expect(e.ms.editing?.isNew, isTrue);
        expect(e.ms.editing?.path, c.added);
        expect(wi358NodeAt(e.ms.doc, c.added).text, '');

        e.map.endEdit();

        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.canUndo, isFalse);
        expect(e.ms.undoLabel, isNull);
      });
    }

    test(
      'a new node typed into and cleared again is removed when editing ends',
      () async {
        final e = await wi358Map();
        e.map.run(const AddMainBranch());
        e.map.updateEditText('W');
        e.map.updateEditText('');

        e.map.endEdit();

        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test('a new node given text stays when editing ends', () async {
      final e = await wi358Map();
      e.map.run(const AddMainBranch());
      e.map.updateEditText('Walk');

      e.map.endEdit();

      expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Stay', 'Walk']);
      expect(e.ms.selection, [3]);
      expect(e.ms.canUndo, isTrue);
      e.map.undo();
      expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Stay']);
    });

    test('AddParent then endEdit with empty text removes the new parent and its child is back at its old position with no undo step', () async {
      final e = await wi358Map();
      e.map.select([1, 0]);

      e.map.run(const AddParent([1, 0]));

      expect(e.ms.editing?.isNew, isTrue);
      expect(e.ms.editing?.path, [1, 0]);
      expect(wi358NodeAt(e.ms.doc, [1, 0]).text, '');
      expect(wi358NodeAt(e.ms.doc, [1, 0, 0]).text, 'Market');

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(wi358NodeAt(e.ms.doc, [1, 0]).text, 'Market');
      expect(wi358NodeAt(e.ms.doc, [1]).children, hasLength(1));
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.undoLabel, isNull);
    });
  });

  group('an existing node edited to empty (AC13)', () {
    test('editing an existing node to empty keeps it as an empty node in one undo step', () async {
      final e = await wi358Map();
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('');

      e.map.endEdit();

      expect(e.ms.doc.mainBranches, hasLength(3));
      expect(wi358NodeAt(e.ms.doc, [2]).text, '');
      expect(e.ms.selection, [2]);
      expect(e.ms.canUndo, isTrue);
      expect(e.state.contentMd, isNot(wi358Body));

      e.map.undo();

      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay');
      expect(e.state.contentMd, wi358Body);
      expect(e.ms.canUndo, isFalse);
    });
  });
}
