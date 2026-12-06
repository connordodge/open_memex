// WI #369 (B7; design pack packs/369.md, board X1 cells 01-03, flow boards
// C1, C2, C6): goldens of the selected card, the node menu, the multi-select
// chip and the undo toast on the canvas, in the fonts and Lucide icons the
// app ships. The board uses the X1 cell 01 layout (Weekly review linked to
// Inbox zero habit, Reading queue and Q1 goals) in a 450x252 canvas pane
// (cell 03: 920x252).
//
// The implementer writes the golden files with
// `flutter test --update-goldens test/widgets/canvas_selection_golden_test.dart`
// and reports each golden's mismatch against its board cell
// (design/348-mind-maps/packs/369/C1-…, C6-…, C2-…; tolerance 3 % differing
// pixels) in the PR body. The comparator here allows 0.5 % for text
// antialiasing across machines.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

class _Wi369TolerantComparator extends LocalFileComparator {
  _Wi369TolerantComparator(super.testFile, this.tolerance);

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

Finder get _wi369Screen => find.byType(MaterialApp);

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
    goldenFileComparator = _Wi369TolerantComparator(
      Uri.parse('${local.basedir}canvas_selection_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'a selected card on the canvas matches its golden for board X1 cell 01',
    (tester) async {
      final r = await pumpWi369(
        tester,
        size: const Size(450, 252),
        dropStrip: false,
      );
      await r.click(W369.reading);
      await r.pause();
      expect(r.selectedIds(), {W369.reading});
      await expectLater(
        _wi369Screen,
        matchesGoldenFile('goldens/canvas_369_selected_card.png'),
      );
    },
    variant: macOnly,
  );

  testWidgets(
    'the node menu on a selected card matches its golden for board C1',
    (tester) async {
      final r = await pumpWi369(
        tester,
        size: const Size(450, 252),
        dropStrip: false,
      );
      await r.rightClick(W369.reading);
      await r.pause();
      expect(r.menu, findsOneWidget);
      await expectLater(
        _wi369Screen,
        matchesGoldenFile('goldens/canvas_369_node_menu.png'),
      );
    },
    variant: macOnly,
  );

  testWidgets(
    'two selected cards and the selection chip match their golden for board C6',
    (tester) async {
      final r = await pumpWi369(
        tester,
        size: const Size(450, 252),
        dropStrip: false,
      );
      await r.click(W369.inbox);
      await r.pause();
      await r.shiftClick(W369.reading);
      await r.pause();
      expect(r.chip, findsOneWidget);
      await expectLater(
        _wi369Screen,
        matchesGoldenFile('goldens/canvas_369_selection_chip.png'),
      );
    },
    variant: macOnly,
  );

  testWidgets(
    'the undo toast after removing one card matches its golden for board C2',
    (tester) async {
      final r = await pumpWi369(
        tester,
        size: const Size(920, 252),
        dropStrip: false,
      );
      await r.click(W369.reading);
      await r.backspace();
      await r.land();
      await r.pause();
      expect(r.toast, findsOneWidget);
      await expectLater(
        _wi369Screen,
        matchesGoldenFile('goldens/canvas_369_undo_toast.png'),
      );
    },
    variant: macOnly,
  );
}
