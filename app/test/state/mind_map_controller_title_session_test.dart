// WI #373 (C3, Spec #349 R14, R26, R53; D15): the controller's title session,
// the central node's edit on the phone (`startTitleEdit`). It shows the
// central node edited and selected, keeps the typed text without writing it
// (the title changes through `renameOpenNote`), ends with no write and no
// undo step, and a command or a change from elsewhere meets it like any edit
// session. Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';

import '../support/mind_map_controller_rig.dart';

void main() {
  test('a title session shows the central node edited and selected', () async {
    final e = await wi358Map();
    e.map.select([1]);

    e.map.startTitleEdit();

    final editing = e.ms.editing!;
    expect(editing.path, isEmpty);
    expect(editing.text, wi358Title);
    expect(editing.isNew, isFalse);
    expect(e.ms.selection, isEmpty, reason: 'the central node is selected');
    expect(e.ms.canUndo, isFalse);
  });

  test(
    'typing in a title session writes nothing and adds no undo step',
    () async {
      final e = await wi358Map();
      e.map.startTitleEdit();

      e.map.updateEditText('Weekend plan, longer');
      e.map.updateEditText('Weekend');

      expect(e.ms.editing!.text, 'Weekend');
      expect(e.ms.doc.central.text, wi358Title, reason: 'the title is not set');
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse);
      await e.fireDebounce();
      expect(e.updates, isEmpty, reason: 'nothing is saved');
    },
  );

  test('typing the same text again changes nothing', () async {
    final e = await wi358Map();
    e.map.startTitleEdit();
    final states = <MindMapControllerState>[];
    e.c.listen<MindMapControllerState>(
      mindMapControllerProvider(wi358MapId),
      (_, next) => states.add(next),
    );

    e.map.updateEditText(wi358Title);

    expect(states, isEmpty, reason: 'no state change for the same text');
  });

  test('ending a title session keeps the central node selected with no write and no undo step', () async {
    final e = await wi358Map();
    e.map.startTitleEdit();
    e.map.updateEditText('Weekend away');

    e.map.endEdit();

    expect(e.ms.editing, isNull);
    expect(e.ms.selection, isEmpty);
    expect(e.ms.doc.central.text, wi358Title);
    expect(e.ms.canUndo, isFalse);
    expect(e.ms.undoLabel, isNull);
    await e.fireDebounce();
    expect(e.updates, isEmpty);
  });

  test('a title session does not start while another node is edited', () async {
    final e = await wi358Map();
    e.map.select([0]);
    e.map.startEdit();
    expect(e.ms.editing!.path, [0]);

    e.map.startTitleEdit();

    expect(e.ms.editing!.path, [0], reason: 'the first session stands');
    expect(e.ms.editing!.text, 'See');
  });

  test(
    'a title session does not start while the map cannot be written',
    () async {
      final e = await wi358Map(canWrite: false);

      e.map.startTitleEdit();

      expect(e.ms.editing, isNull);
    },
  );

  test(
    'a command during a title session ends it and runs on the paths shown',
    () async {
      final e = await wi358Map();
      e.map.startTitleEdit();
      e.map.updateEditText('Weekend away');

      e.map.run(const AddChild([1]));

      expect(e.ms.editing!.path, [1, 1], reason: 'the new child of Eat');
      expect(e.ms.editing!.isNew, isTrue);
      expect(
        e.ms.doc.central.text,
        wi358Title,
        reason: 'the typed title stays out',
      );
      expect(wi358NodeAt(e.ms.doc, [1, 1]).text, '');
      expect(wi358NodeAt(e.ms.doc, [2]).text, 'Stay', reason: 'paths unmoved');
    },
  );

  test(
    'a change from elsewhere during a title session applies once when it ends',
    () async {
      final e = await wi358Map();
      final states = <MindMapControllerState>[];
      e.c.listen<MindMapControllerState>(
        mindMapControllerProvider(wi358MapId),
        (_, next) => states.add(next),
      );
      bool arrived(MindMapControllerState s) =>
          s.doc.mainBranches.any((n) => n.text == 'Walk');
      e.map.startTitleEdit();

      expect(
        await e.external(body: wi358BodyWith('- Eat\n', '- Walk\n- Eat\n')),
        isTrue,
      );
      e.map.updateEditText('Weekend away');

      expect(states.where(arrived), isEmpty, reason: 'not while editing');
      expect(e.ms.editing!.text, 'Weekend away');

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(wi358MainTexts(e.ms.doc), ['See', 'Walk', 'Eat', 'Stay']);
      var rises = 0;
      var was = false;
      for (final s in states) {
        final now = arrived(s);
        if (now && !was) rises++;
        was = now;
      }
      expect(rises, 1, reason: 'applied once');
      expect(
        e.ms.selection,
        isEmpty,
        reason: 'the central node stays selected',
      );
      expect(e.ms.canUndo, isFalse);
    },
  );
}
