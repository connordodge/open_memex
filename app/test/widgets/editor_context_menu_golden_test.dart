// WI #330 AC8 (Spec #327 TD10; design pack
// design/325-table-insert/packs/330.md, board D3): a golden of the shared
// editor context menu with D3's rows (a highlighted first item, a
// separator, then four items), in the fonts and Lucide icons the app ships,
// on the editor's surface1.
//
// The golden is a 210 x 160 window with the menu opened at (10, 10), so it
// lines up with the D3 board crop at (240, 140, 210, 160) (D3 draws the
// menu at 250, 150). The implementer writes the golden with
// `flutter test --update-goldens test/widgets/editor_context_menu_golden_test.dart`
// and reports its mismatch % against that crop of
// design/325-table-insert/packs/330/D3.png in the PR body (no threshold).
// The comparator allows a 0.5% pixel difference for text antialiasing
// across machines. Keys are test-only (`g-…`).
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';

import '../support/font_fetch_hold.dart';

const Key _g330GoldenKey = ValueKey<String>('g330-golden');

class _G330TolerantComparator extends LocalFileComparator {
  _G330TolerantComparator(super.testFile, this.tolerance);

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

const Map<int, String> _g330Weights = {
  400: 'Regular',
  500: 'Medium',
  600: 'SemiBold',
  700: 'Bold',
};

Future<void> _g330LoadFamily(String family) async {
  for (final MapEntry(key: weight, value: word) in _g330Weights.entries) {
    final file = File('assets/google_fonts/$family-$word.ttf');
    if (!file.existsSync()) continue;
    final name = weight == 400 ? '${family}_regular' : '${family}_$weight';
    final loader = FontLoader(name)
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await loader.load();
  }
}

void main() {
  holdFontFetches();

  GoldenFileComparator? previous;
  setUpAll(() async {
    await _g330LoadFamily('InterTight');
    final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
      ..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      );
    await lucide.load();
    previous = goldenFileComparator;
    final local = goldenFileComparator as LocalFileComparator;
    goldenFileComparator = _G330TolerantComparator(
      Uri.parse('${local.basedir}editor_context_menu_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the shared menu with the D3 rows and its first row highlighted matches its golden for board D3',
    (tester) async {
      tester.view
        ..physicalSize = const Size(210, 160)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmTheme(),
          debugShowCheckedModeBanner: false,
          builder: (_, child) =>
              RepaintBoundary(key: _g330GoldenKey, child: child),
          home: ColoredBox(
            color: OmColors.surface1,
            child: Builder(
              builder: (c) {
                context = c;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      final controller = ContextMenuController();
      addTearDown(controller.remove);
      void none() {}
      controller.show(
        context: context,
        contextMenuBuilder: (_) => EditorContextMenu(
          anchor: const Offset(10, 10),
          items: [
            EditorMenuItem(
              key: const Key('g-insert'),
              label: 'Insert Table…',
              onSelected: none,
            ),
            const EditorMenuItem.separator(key: Key('g-sep')),
            EditorMenuItem(
              key: const Key('g-copy'),
              label: 'Copy',
              onSelected: none,
            ),
            EditorMenuItem(
              key: const Key('g-cut'),
              label: 'Cut',
              onSelected: none,
            ),
            EditorMenuItem(
              key: const Key('g-paste'),
              label: 'Paste',
              onSelected: none,
            ),
            EditorMenuItem(
              key: const Key('g-select-all'),
              label: 'Select All',
              onSelected: none,
            ),
          ],
          onClose: (_, {required restoreFocus}) {},
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('g-insert')),
        findsOneWidget,
        reason: 'the menu renders the D3 rows',
      );
      // D3 draws the highlight on the first row: the pointer rests on it.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(205, 155));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('g-insert'))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await expectLater(
        find.byKey(_g330GoldenKey),
        matchesGoldenFile('goldens/editor_context_menu_d3.png'),
      );
    },
  );
}
