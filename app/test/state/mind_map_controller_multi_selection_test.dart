// MindMapController's multi-selection (the Map view's selection box and
// ⇧-click) and deleteMany (Delete on a multi-selection). Index paths of
// wi358Body: See [0], Castle [0,0], Tram 28 [0,1], Eat [1], Market [1,0],
// Stay [2].
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import '../support/mind_map_controller_rig.dart';

void main() {
  group('selectMany', () {
    test('keeps body order, skips missing paths and acts on the first '
        'node that is not the central one', () async {
      final e = await wi358Map();

      e.map.selectMany([
        [2],
        [0, 1],
        [9],
        [],
      ]);

      expect(e.ms.multiSelection, [
        [],
        [0, 1],
        [2],
      ]);
      expect(e.ms.selection, [0, 1]);
    });

    test('one node is a plain selection and none clears it', () async {
      final e = await wi358Map();

      e.map.selectMany([
        [1],
        [9],
      ]);
      expect(e.ms.selection, [1]);
      expect(e.ms.multiSelection, isEmpty);

      e.map.selectMany(const []);
      expect(e.ms.selection, isNull);
    });

    test('a write clears the multi-selection', () async {
      final e = await wi358Map();
      e.map.selectMany([
        [0],
        [1],
      ]);

      e.map.run(const ToggleTask([2]));

      expect(e.ms.multiSelection, isEmpty);
    });

    test('starting an edit clears the multi-selection', () async {
      final e = await wi358Map();
      e.map.selectMany([
        [0],
        [1],
      ]);

      e.map.startEdit();

      expect(e.ms.editing!.path, [0]);
      expect(e.ms.multiSelection, isEmpty);
    });
  });

  group('deleteMany', () {
    test('deletes every branch in one write and one undo step, skipping '
        'the central node and nodes inside a deleted branch', () async {
      final e = await wi358Map();

      e.map.deleteMany([
        [],
        [0],
        [0, 1],
        [1, 0],
      ]);

      expect(e.ms.doc.toBody(), '- Eat\n- Stay\n');
      expect(e.ms.undoLabel, 'Delete 2 nodes');

      e.map.undo();
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.canUndo, isFalse, reason: 'one step');
    });

    test('a single node is an ordinary Delete', () async {
      final e = await wi358Map();

      e.map.deleteMany([
        [2],
      ]);

      expect(e.ms.doc.toBody(), wi358Body.replaceFirst('- Stay\n', ''));
      expect(e.ms.undoLabel, 'Delete “Stay”');
    });
  });
}
