// WI #367 (AC 17): the `Wi89Canvas` double records `renameCanvas`,
// `deleteCanvas` and `removeFromCanvas` with their arguments, before it
// throws a set `writeError`, as it does for `moveNode` and `addToCanvas`, so
// B7 and B8 count calls. It never runs a CLI.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';

import '../support/canvas_seeds.dart';

void main() {
  test(
    'Wi89Canvas records renames deletes and removes with their arguments',
    () async {
      final canvas = Wi89Canvas();
      await canvas.renameCanvas(
        canvasId: 'c-367',
        title: 'Weekly review 2',
        expectedVersion: 3,
      );
      await canvas.deleteCanvas(canvasId: 'c-367', expectedVersion: 4);
      await canvas.removeFromCanvas(canvasId: 'c-367', noteId: 'n-367');
      await canvas.removeFromCanvas(canvasId: 'c-368', noteId: 'n-368');

      expect(canvas.renames, [
        (canvasId: 'c-367', title: 'Weekly review 2', expectedVersion: 3),
      ]);
      expect(canvas.deletes, [(canvasId: 'c-367', expectedVersion: 4)]);
      expect(canvas.removes, [
        (canvasId: 'c-367', noteId: 'n-367'),
        (canvasId: 'c-368', noteId: 'n-368'),
      ]);
      // The edits are not moves or adds.
      expect(canvas.moves, isEmpty);
      expect(canvas.adds, isEmpty);
    },
  );

  test(
    'Wi89Canvas records each canvas edit before throwing a set writeError',
    () async {
      final canvas = Wi89Canvas();
      final error = MemexException(
        'canvas rename failed: version conflict',
        kind: MemexErrorKind.versionConflict,
        code: 'version_conflict',
      );
      canvas.writeError = error;

      await expectLater(
        canvas.renameCanvas(
          canvasId: 'c-367',
          title: 'Weekly review 2',
          expectedVersion: 3,
        ),
        throwsA(same(error)),
      );
      await expectLater(
        canvas.deleteCanvas(canvasId: 'c-367', expectedVersion: 3),
        throwsA(same(error)),
      );
      await expectLater(
        canvas.removeFromCanvas(canvasId: 'c-367', noteId: 'n-367'),
        throwsA(same(error)),
      );

      expect(canvas.renames, [
        (canvasId: 'c-367', title: 'Weekly review 2', expectedVersion: 3),
      ]);
      expect(canvas.deletes, [(canvasId: 'c-367', expectedVersion: 3)]);
      expect(canvas.removes, [(canvasId: 'c-367', noteId: 'n-367')]);
    },
  );

  test(
    'Wi89Canvas canvas edits succeed without a CLI when no writeError is set',
    () async {
      // The double has no MemexCli: an edit that fell through to
      // LocalCanvasAccess would throw StateError instead of answering.
      final canvas = Wi89Canvas();
      final info = await canvas.renameCanvas(
        canvasId: 'c-367',
        title: 'Weekly review 2',
        expectedVersion: 3,
      );
      expect(info.canvasId, 'c-367');
      expect(info.title, 'Weekly review 2');
      // The renamed canvas is one version on, as `memex canvas rename` answers.
      expect(info.version, 4);
      expect(info.createdAt, 0);
      expect(info.updatedAt, 1759500000001);
      await canvas.deleteCanvas(canvasId: 'c-367', expectedVersion: 3);
      await canvas.removeFromCanvas(canvasId: 'c-367', noteId: 'n-367');
      expect(
        [canvas.renames.length, canvas.deletes.length, canvas.removes.length],
        [1, 1, 1],
      );
    },
  );
}
