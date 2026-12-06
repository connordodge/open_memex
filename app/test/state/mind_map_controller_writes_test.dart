// WI #358 (A4, Spec #349 TD5, R16, R51; D2, D9): MindMapController reads
// the editor's map note and writes each command through the one
// EditorController: a changed body through `onContentChanged`, then a
// changed view state through `onViewStateChanged`, only for the parts that
// changed, so B4's debounce sends body and `mind_map` in one `updateNote`.
// A refused or unchanged command writes nothing and adds no undo step.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import '../support/mind_map_controller_rig.dart';

void main() {
  group('reading the editor (AC1)', () {
    test('the controller shows the parse of the editor title and body with the lenient view state and nothing selected', () async {
      // A stored mind_map with malformed entries and an unknown key.
      final db = wi358Vault(
        mindMapJson:
            '{"layout":"right","collapsed":[["See"],[3],"Eat"],'
            '"sides":{"Eat":"left","Stay":"up"},"zoom":2}',
      );
      final e = await wi358Map(db: db);
      final s = e.ms;

      expect(s.doc.title, wi358Title);
      expect(s.doc.central.text, wi358Title);
      expect(s.doc.toBody(), wi358Body);
      expect(wi358MainTexts(s.doc), ['See', 'Eat', 'Stay']);
      expect(wi358NodeAt(s.doc, [0, 1]).text, 'Tram 28');
      expect(s.viewState.layout, MindMapLayoutStyle.right);
      expect(s.viewState.collapsed, [
        ['See'],
      ]);
      expect(s.viewState.sides, {'Eat': MindMapSide.left});
      expect(s.selection, isNull);
      expect(s.editing, isNull);
      expect(s.canUndo, isFalse);
      expect(s.canRedo, isFalse);
      expect(s.undoLabel, isNull);
      expect(s.redoLabel, isNull);
      expect(s.refusal, isNull);
      expect(e.calls, isEmpty);
    });

    test(
      'the controller follows text and a title typed in Text view',
      () async {
        final e = await wi358Map();
        expect(e.ms.doc.toBody(), wi358Body);
        final typed = '$wi358Body- Walk\n';
        e.editor.onContentChanged(typed);
        e.editor.onTitleChanged('Long weekend');
        await e.fireDebounce();

        final s = e.ms;
        expect(s.doc.toBody(), typed);
        expect(s.doc.central.text, 'Long weekend');
        expect(wi358MainTexts(s.doc), ['See', 'Eat', 'Stay', 'Walk']);
      },
    );
  });

  group('fold writes (AC2, AC3)', () {
    test('a fold gives one view state write and no content write and one updateNote with the fold and the unchanged body', () async {
      final e = await wi358Map();

      e.map.run(const ToggleFold([0]));

      expect(e.calls, ['view']);
      expect(e.state.contentMd, wi358Body);
      expect(e.state.mindMap, {
        'collapsed': [
          ['See'],
        ],
      });
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
      expect(e.updates, isEmpty, reason: 'the debounce has not fired');

      await e.fireDebounce();

      expect(e.updates, ['updateNote:$wi358MapId@3']);
      expect(e.notes.updateBodies, [wi358Body]);
      expect(e.notes.updateMindMaps, [
        {
          'collapsed': [
            ['See'],
          ],
        },
      ]);
      expect(e.storedMindMap, {
        'collapsed': [
          ['See'],
        ],
      });
      expect(e.stored(wi358MapId).contentMd, wi358Body);
    });

    test(
      'a fold then an unfold within the debounce gives no updateNote',
      () async {
        // A stored mind_map the unfold writes back exactly (B4 compares the
        // map it would send with the stored one).
        final e = await wi358Map(db: wi358Vault(mindMap: {'layout': 'right'}));

        e.map.run(const ToggleFold([0]));
        expect(e.state.mindMap, {
          'layout': 'right',
          'collapsed': [
            ['See'],
          ],
        });
        e.clock.advance(const Duration(milliseconds: 200));
        e.map.run(const ToggleFold([0]));
        await e.fireDebounce();

        expect(e.calls, ['view', 'view']);
        expect(e.state.mindMap, {'layout': 'right'});
        expect(e.updates, isEmpty);
        expect(e.ms.viewState.collapsed, isEmpty);
        expect(e.ms.viewState.layout, MindMapLayoutStyle.right);
        expect(e.storedMindMap, {'layout': 'right'});
      },
    );

    test('on a map with no stored mind_map a fold then an unfold within the debounce gives no updateNote', () async {
      // D9a: the unfold hands the editor null, the stored value itself.
      final e = await wi358Map();
      expect(e.state.mindMap, isNull);
      expect(e.storedMindMap, isNull);

      e.map.run(const ToggleFold([0]));
      expect(e.state.mindMap, {
        'collapsed': [
          ['See'],
        ],
      });
      e.clock.advance(const Duration(milliseconds: 200));
      e.map.run(const ToggleFold([0]));
      await e.fireDebounce();

      expect(e.calls, ['view', 'view']);
      expect(e.state.mindMap, isNull);
      expect(e.updates, isEmpty);
      expect(e.ms.viewState.collapsed, isEmpty);
      expect(e.storedMindMap, isNull);
      expect(e.stored(wi358MapId).contentMd, wi358Body);
    });
  });

  group('text writes (AC4, AC5)', () {
    test(
      'SetText gives one updateNote with the new body and no mindMap',
      () async {
        final e = await wi358Map();
        final renamed = wi358BodyWith('- Stay\n', '- Stay in Alfama\n');

        e.map.run(const SetText([2], 'Stay in Alfama'));

        expect(e.calls, ['content']);
        expect(e.state.contentMd, renamed);
        expect(e.ms.doc.toBody(), renamed);
        expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay in Alfama');

        await e.fireDebounce();

        expect(e.updates, ['updateNote:$wi358MapId@3']);
        expect(e.notes.updateBodies, [renamed]);
        expect(e.notes.updateMindMaps, [null]);
        expect(e.storedMindMap, isNull);
      },
    );

    test('SetText on a map whose stored mind_map spells out the defaults sends no mindMap', () async {
      final db = wi358Vault(mindMap: {'layout': 'balanced'});
      final e = await wi358Map(db: db);

      e.map.run(const SetText([2], 'Hostel'));
      await e.fireDebounce();

      expect(e.calls, ['content']);
      expect(e.notes.updateBodies, [wi358BodyWith('- Stay\n', '- Hostel\n')]);
      expect(e.notes.updateMindMaps, [null]);
      expect(e.storedMindMap, {'layout': 'balanced'});
    });

    test('renaming a folded node writes the body then the view state and saves both in one updateNote', () async {
      final db = wi358Vault(
        mindMap: {
          'collapsed': [
            ['See'],
          ],
        },
      );
      final e = await wi358Map(db: db);
      final renamed = wi358BodyWith('- See\n', '- Sights\n');

      e.map.run(const SetText([0], 'Sights'));

      expect(e.calls, ['content', 'view']);
      expect(e.state.contentMd, renamed);
      expect(e.state.mindMap, {
        'collapsed': [
          ['Sights'],
        ],
      });

      await e.fireDebounce();

      expect(e.updates, ['updateNote:$wi358MapId@3']);
      expect(e.notes.updateBodies, [renamed]);
      expect(e.notes.updateMindMaps, [
        {
          'collapsed': [
            ['Sights'],
          ],
        },
      ]);
      expect(e.ms.viewState.collapsed, [
        ['Sights'],
      ]);
    });
  });

  group('refused and unchanged commands (AC6)', () {
    test(
      'Return on the central node is refused with no write and no undo step',
      () async {
        final e = await wi358Map();

        e.map.run(const AddSiblingBelow([]));
        await e.fireDebounce();

        expect(e.calls, isEmpty);
        expect(e.updates, isEmpty);
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.editing, isNull);
        expect(e.ms.canUndo, isFalse);
        expect(e.ms.undoLabel, isNull);
      },
    );

    test('a refused or unchanged command after a fold keeps the fold as the only undo step', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      await e.fireDebounce();
      expect(e.calls, ['view']);

      for (final command in <MindMapCommand>[
        const AddSiblingBelow([]), // central node
        const Delete([]), // central node
        const MoveUp([0]), // already first
        const MoveDown([2]), // already last
        const SetSide([0, 0], MindMapSide.left), // main branches only
        const Indent([0]), // no sibling above
        const Outdent([1]), // already a main branch
        const ToggleFold([2]), // a leaf: nothing to fold
      ]) {
        e.map.run(command);
      }
      await e.fireDebounce();

      expect(e.calls, ['view']);
      expect(e.updates, ['updateNote:$wi358MapId@3']);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Fold “See”');

      e.map.undo();
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.viewState.collapsed, isEmpty);
    });

    test('turning an already linked node into a note writes nothing and adds no step', () async {
      final e = await wi358Map();
      e.map.run(const Link([2], 'Hotel list'));
      await e.fireDebounce();
      expect(e.calls, ['content']);
      final linked = e.ms.doc.toBody();
      expect(linked, wi358BodyWith('- Stay\n', '- [[Hotel list|Stay]]\n'));
      e.calls.clear();

      e.map.run(const TurnIntoNote([2], 'Stay'));
      await e.fireDebounce();

      expect(e.calls, isEmpty);
      expect(e.updates, hasLength(1));
      expect(e.ms.doc.toBody(), linked);
      expect(e.ms.undoLabel, 'Link “Stay”');
    });
  });
}
