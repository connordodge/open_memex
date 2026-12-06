// WI #370 (B8; design pack packs/370.md, board X1 right column, flow boards
// C3, C4, C5): goldens of the canvas row menu (with the right-clicked row's
// surface4 fill and accentSoft outline), the delete confirm (Cancel the
// default, with its focus ring) and the rename dialog, in the fonts and
// Lucide icons the app ships.
//
// The implementer writes the golden files with
// `flutter test --update-goldens test/widgets/sidebar/canvas_row_menu_golden_test.dart`
// and reports each golden's mismatch against its board
// (design/348-mind-maps/packs/370/C3-…, C4-…, C5-…; tolerance 3 % differing
// pixels) in the PR body. A dialog golden captures the nearest repaint
// boundary above the dialog's key; give the dialog its own RepaintBoundary to
// crop it to the board. The comparator here allows 0.5 % for text
// antialiasing across machines.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../../support/canvas_wi370.dart';
import '../../support/mac_editing.dart';

class _Wi370TolerantComparator extends LocalFileComparator {
  _Wi370TolerantComparator(super.testFile, this.tolerance);

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

void main() {
  GoldenFileComparator? previous;
  setUpAll(() async {
    final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
      ..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      );
    await lucide.load();
    previous = goldenFileComparator;
    final local = goldenFileComparator as LocalFileComparator;
    goldenFileComparator = _Wi370TolerantComparator(
      Uri.parse('${local.basedir}canvas_row_menu_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the canvas row menu on a right-clicked row matches its golden for board C3',
    (tester) async {
      final r = await pumpWi370(
        tester,
        size: const Size(402, 122),
        tabs: const [NoteTab(W370.note)],
      );
      await r.rightClick(W370.weekly);
      expect(r.menu, findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/canvas_370_row_menu.png'),
      );
    },
    variant: macOnly,
  );

  testWidgets('the delete confirm matches its golden for board C4', (
    tester,
  ) async {
    final r = await pumpWi370(tester, size: const Size(800, 600));
    await r.openDelete(W370.weekly);
    expect(r.deleteDialog, findsOneWidget);
    await expectLater(
      r.deleteDialog,
      matchesGoldenFile('goldens/canvas_370_delete_confirm.png'),
    );
  }, variant: macOnly);

  testWidgets('the rename dialog matches its golden for board C5', (
    tester,
  ) async {
    final r = await pumpWi370(tester, size: const Size(800, 600));
    await r.openRename(W370.weekly);
    expect(r.renameDialog, findsOneWidget);
    await expectLater(
      r.renameDialog,
      matchesGoldenFile('goldens/canvas_370_rename.png'),
    );
  }, variant: macOnly);

  testWidgets(
    'the rename dialog with a title_conflict error matches its golden',
    (tester) async {
      final r = await pumpWi370(tester, size: const Size(800, 600));
      r.canvas.writeError = wi370C1(
        'canvas rename',
        'title_conflict',
        'a canvas titled Q1 plans already exists',
        {'existing_id': W370.q1},
      );
      await r.openRename(W370.weekly);
      await r.type('Q1 plans');
      await r.enter();
      expect(r.renameError, findsOneWidget);
      await expectLater(
        r.renameDialog,
        matchesGoldenFile('goldens/canvas_370_rename_error.png'),
      );
    },
    variant: macOnly,
  );
}
