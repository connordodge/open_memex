// WI #360 (A6, Spec #349 R17, R28; review r2): `mindMapPathAfterRemoval`
// carries the index path of a node of the map through the removal of an
// empty new node (or new parent) that ending its edit performs. Sibling
// texts may repeat (R17), so a node is never found again by its text.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_editing_layer.dart';

void main() {
  group('AC17 an index path carried through the removal of an empty node', () {
    test('paths before and beside the removed node stay as they are', () {
      expect(mindMapPathAfterRemoval([0, 0], [0, 1], 0), [0, 0]);
      expect(mindMapPathAfterRemoval([0, 0, 4], [0, 1], 0), [0, 0, 4]);
      expect(mindMapPathAfterRemoval([1, 5], [0, 1], 0), [1, 5]);
      expect(mindMapPathAfterRemoval([0], [0, 1], 0), [0]);
      expect(mindMapPathAfterRemoval([2], [1, 1], 0), [2]);
      expect(mindMapPathAfterRemoval([0, 3], [1, 1], 0), [0, 3]);
    });

    test('later siblings of a removed new node move up one', () {
      expect(mindMapPathAfterRemoval([0, 2], [0, 1], 0), [0, 1]);
      expect(mindMapPathAfterRemoval([0, 3], [0, 1], 0), [0, 2]);
      expect(mindMapPathAfterRemoval([0, 2, 3], [0, 1], 0), [0, 1, 3]);
      expect(mindMapPathAfterRemoval([2], [1], 0), [1]);
      expect(mindMapPathAfterRemoval([2, 0], [1], 0), [1, 0]);
    });

    test('the removed node itself has no path', () {
      expect(mindMapPathAfterRemoval([0, 1], [0, 1], 0), isNull);
      expect(mindMapPathAfterRemoval([1], [1], 0), isNull);
      expect(mindMapPathAfterRemoval([1], [1], 3), isNull);
    });

    test('later siblings of a removed new parent move by its children', () {
      expect(mindMapPathAfterRemoval([0, 2], [0, 1], 2), [0, 3]);
      expect(mindMapPathAfterRemoval([0, 2, 1], [0, 1], 3), [0, 4, 1]);
      expect(mindMapPathAfterRemoval([3], [1], 2), [4]);
      expect(mindMapPathAfterRemoval([0, 2], [0, 1], 1), [0, 2]);
    });

    test('the descendants of a removed new parent move up a level', () {
      expect(mindMapPathAfterRemoval([0, 1, 0], [0, 1], 2), [0, 1]);
      expect(mindMapPathAfterRemoval([0, 1, 1], [0, 1], 2), [0, 2]);
      expect(mindMapPathAfterRemoval([0, 1, 1, 4], [0, 1], 2), [0, 2, 4]);
      expect(mindMapPathAfterRemoval([2, 0, 5], [2], 1), [2, 5]);
    });

    test('a removal of the central node path carries nothing', () {
      expect(mindMapPathAfterRemoval([1, 2], [], 0), [1, 2]);
    });
  });
}
