// WI #329 (Spec #327 R19; design pack design/325-table-insert/packs/329.md):
// goldens of the rendered table grid drawn as boards P2 (text scale 1, a
// 370 px grid) and P4 (the same table at text scale 2, 740 px), in the
// bundled JetBrains Mono, over the editor background (surface1).
//
// The implementer writes the golden files with
// `flutter test --update-goldens test/widgets/table_row_padding_golden_test.dart`
// (from app/) and copies the `WI329 mismatch` lines this file prints into the
// PR body (AC10: reported, no threshold). Each line is the golden render
// against its board crop from the pack PNGs (P2 at (41, 129), 370 x 178; P4
// at (0, 0), 740 x 356); do not re-render the Sketch file. The board's
// column widths are drawn by hand (170 / 110 / 90) while the grid takes
// them from the pack 203 width rule, so some mismatch is expected.
//
// The comparator allows a 0.5% pixel difference for text antialiasing
// across machines.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/editor/table_grid.dart';
import 'package:open_memex_app/src/widgets/editor/text_segment.dart';

import '../support/font_fetch_hold.dart';

const Key _wi329GoldenKey = ValueKey<String>('wi329-golden');

/// Board P2's table (pack 329): Title / Author / Status (centred), the
/// third body row long enough to wrap.
const _wi329BoardTable =
    '| Title | Author | Status |\n'
    '|---|---|:-:|\n'
    '| Salt and Signal | M. Okafor | Reading |\n'
    '| The Quiet Archive | L. Brandt | Queued |\n'
    '| Letters from the Lighthouse Keeper | R. Vance | Queued |\n'
    '| Low Tide Hours | T. Ishida | Done |';

/// A local golden comparator that passes up to [tolerance] (a fraction of
/// pixels) of difference.
class _Wi329TolerantComparator extends LocalFileComparator {
  _Wi329TolerantComparator(super.testFile, this.tolerance);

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

const Map<int, String> _wi329Weights = {
  400: 'Regular',
  500: 'Medium',
  700: 'Bold',
};

/// Registers the bundled JetBrains Mono weights under the names
/// google_fonts gives OmType's mono styles.
Future<void> _wi329LoadMono() async {
  for (final MapEntry(key: weight, value: word) in _wi329Weights.entries) {
    final file = File('assets/google_fonts/JetBrainsMono-$word.ttf');
    if (!file.existsSync()) continue;
    final name = weight == 400
        ? 'JetBrainsMono_regular'
        : 'JetBrainsMono_$weight';
    final loader = FontLoader(name)
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await loader.load();
  }
}

/// Pumps the board table's grid, [width] wide at text scale [scale], in a
/// [width] x [height] box of surface1 (the board crop's size).
Future<void> _wi329PumpBoard(
  WidgetTester tester, {
  required double width,
  required double height,
  required double scale,
}) async {
  tester.view
    ..physicalSize = Size(width + 40, height + 40)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOmTheme(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: _wi329GoldenKey,
          child: SizedBox(
            width: width,
            height: height,
            child: ColoredBox(
              color: OmColors.surface1,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: width,
                    child: TableGrid(
                      text: _wi329BoardTable,
                      style: editorBodyStyle(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The PNG bytes of the golden box as rendered.
Future<Uint8List> _wi329Rendered(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_wi329GoldenKey),
  );
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// The PNG bytes of [crop] of the pack PNG [board].
Future<Uint8List> _wi329BoardCrop(
  WidgetTester tester,
  String board,
  Rect crop,
) async {
  final file = File('../design/325-table-insert/packs/329/$board.png');
  expect(file.existsSync(), isTrue, reason: 'pack PNG $board');
  final bytes = await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
        .drawImageRect(frame.image, crop, Offset.zero & crop.size, Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      crop.width.round(),
      crop.height.round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    frame.image.dispose();
    codec.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// Prints the mismatch of the golden render against board [board]'s crop.
Future<void> _wi329ReportMismatch(
  WidgetTester tester,
  String board,
  Rect crop,
) async {
  final rendered = await _wi329Rendered(tester);
  final expected = await _wi329BoardCrop(tester, board, crop);
  final result = (await tester.runAsync(
    () => GoldenFileComparator.compareLists(rendered, expected),
  ))!;
  // ignore: avoid_print
  print(
    'WI329 mismatch golden vs board $board: '
    '${(result.diffPercent * 100).toStringAsFixed(2)}%',
  );
  result.dispose();
}

void main() {
  holdFontFetches();
  setUpAll(_wi329LoadMono);

  GoldenFileComparator? previous;
  setUpAll(() {
    previous = goldenFileComparator;
    final local = goldenFileComparator as LocalFileComparator;
    goldenFileComparator = _Wi329TolerantComparator(
      Uri.parse('${local.basedir}table_row_padding_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the board P2 table at text scale 1 matches its golden and reports its mismatch against board P2',
    (tester) async {
      await _wi329PumpBoard(tester, width: 370, height: 178, scale: 1);
      await expectLater(
        find.byKey(_wi329GoldenKey),
        matchesGoldenFile('goldens/table_row_padding_p2.png'),
      );
      await _wi329ReportMismatch(
        tester,
        'P2',
        const Rect.fromLTWH(41, 129, 370, 178),
      );
    },
  );

  testWidgets(
    'the board P2 table at text scale 2 matches its golden and reports its mismatch against board P4',
    (tester) async {
      await _wi329PumpBoard(tester, width: 740, height: 356, scale: 2);
      await expectLater(
        find.byKey(_wi329GoldenKey),
        matchesGoldenFile('goldens/table_row_padding_p4.png'),
      );
      await _wi329ReportMismatch(
        tester,
        'P4',
        const Rect.fromLTWH(0, 0, 740, 356),
      );
    },
  );
}
