// WI #359 AC 25 (Spec #349; design pack design/348-mind-maps/packs/359.md):
// goldens of the Map view for boards D1 (the whole map area: top bar, map,
// cluster, status bar), D3-14 (Text badge and tooltip), D3-15 (the Map/Text
// toggle in Text view) and D3-17 (the conflict banner), in the fonts and
// Lucide icons the app ships.
//
// Each test pins the app's rendering with `matchesGoldenFile` (the
// implementer writes the goldens with `flutter test --update-goldens
// test/widgets/mind_map/mind_map_golden_test.dart`; the comparator allows
// 0.5% for antialiasing across machines) and compares the same region with
// the board PNG: a pixel differs when a channel differs by more than
// 24/255, as pack 357's map test counts. Each prints a `WI359 mismatch`
// line for the PR body. Pack 359 names no tolerance: D1's map area must
// stay within 6% (pack 357's real-measurer bound plus the chrome, with
// #360's hint strip and "+" handle not yet drawn). The D3 cells, drawn as
// vignettes around one component, compare that component: measured on the
// shipped Inter Tight / JetBrains Mono rasterisation against the Sketch
// export, text-only crops differ by 11-12% (tooltip 12.1, toggle 11.5,
// banner 11.8) and the 58x22 chip by 17.7% (its 1 px border and r4 corners
// are antialiased differently), so those bounds are 15% and 20%. The
// goldens pin the app's own rendering at 0.5%. Because a pixel count that
// loose says little about layout, each D3 cell also compares the ink box
// inside the component (padding, text lines, button rects, which text
// antialiasing does not move): within 3 px of the board's (measured 1-2 px;
// the banner on a one node map, so no map node shows through it).
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/mind_map_pump.dart';

const _packDir = '../design/348-mind-maps/packs/359';

class _Wi359TolerantComparator extends LocalFileComparator {
  _Wi359TolerantComparator(super.testFile, this.tolerance);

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

/// The RGBA pixels of [rect] of board [board].
Future<Uint8List> _boardPixels(
  WidgetTester tester,
  String board,
  Rect rect,
) async {
  final file = File('$_packDir/$board.png');
  expect(file.existsSync(), isTrue, reason: board);
  final bytes = await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
        .drawImageRect(frame.image, rect, Offset.zero & rect.size, Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      rect.width.round(),
      rect.height.round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    frame.image.dispose();
    codec.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// The percentage of pixels of the app's [app] region and the board's
/// [boardRect] (same size) that differ by more than 24/255 in a channel.
Future<double> _mismatch(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Rect app,
  Rect boardRect,
) async {
  final size = Size(
    boardRect.width.roundToDouble(),
    boardRect.height.roundToDouble(),
  );
  final mine = await h.pixels(app.topLeft & size);
  final theirs = await _boardPixels(tester, board, boardRect.topLeft & size);
  expect(mine.length, theirs.length, reason: '$board region sizes');
  var differing = 0;
  for (var i = 0; i < mine.length; i += 4) {
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  final percent = 100 * differing / (size.width * size.height);
  // ignore: avoid_print
  print('WI359 mismatch $board: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// The box of the pixels in [rgba] (a [size] region, RGBA) that are not the
/// region's background, ignoring [inset] px at every edge (the component's
/// own border and shadow): the extent of what the component draws inside,
/// which does not depend on how text is antialiased. The background is the
/// most common colour.
Rect _inkBounds(Uint8List rgba, Size size, {int inset = 4}) {
  final w = size.width.round();
  final h = size.height.round();
  final counts = <int, int>{};
  int at(int x, int y) {
    final i = 4 * (y * w + x);
    return (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2];
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      counts.update(at(x, y), (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final bg = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  bool differs(int c) {
    for (final shift in [16, 8, 0]) {
      if ((((c >> shift) & 0xff) - ((bg >> shift) & 0xff)).abs() > 24) {
        return true;
      }
    }
    return false;
  }

  var left = w, top = h, right = -1, bottom = -1;
  for (var y = inset; y < h - inset; y++) {
    for (var x = inset; x < w - inset; x++) {
      if (!differs(at(x, y))) continue;
      left = math.min(left, x);
      top = math.min(top, y);
      right = math.max(right, x + 1);
      bottom = math.max(bottom, y + 1);
    }
  }
  return Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right.toDouble(),
    bottom.toDouble(),
  );
}

/// How far the ink of the app's [app] region lies from the ink of board
/// [board]'s [boardRect] (same size): the largest difference of the four
/// edges of the two ink boxes, in px. Printed as `WI359 ink`.
Future<double> _inkOffset(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Rect app,
  Rect boardRect, {
  int inset = 4,
}) async {
  final size = Size(
    boardRect.width.roundToDouble(),
    boardRect.height.roundToDouble(),
  );
  final mine = _inkBounds(
    await h.pixels(app.topLeft & size),
    size,
    inset: inset,
  );
  final theirs = _inkBounds(
    await _boardPixels(tester, board, boardRect.topLeft & size),
    size,
    inset: inset,
  );
  final offset = [
    (mine.left - theirs.left).abs(),
    (mine.top - theirs.top).abs(),
    (mine.right - theirs.right).abs(),
    (mine.bottom - theirs.bottom).abs(),
  ].reduce(math.max);
  // ignore: avoid_print
  print('WI359 ink $board: app $mine board $theirs offset $offset px');
  return offset;
}

/// How far (px) the ink inside a D3 component may lie from the board's: its
/// layout (padding, line positions, button rects) is the design's within a
/// pixel or two, whatever the text antialiasing does to the pixel counts.
const _inkBound = 3.0;

/// A list, one paragraph and one heading (D3-14's "1 paragraph and 1
/// heading").
const _offMapBody =
    '- Getting there\n'
    '- See\n'
    '\n'
    'Packing list is in the shared doc.\n'
    '\n'
    '## Later\n';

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
    goldenFileComparator = _Wi359TolerantComparator(
      Uri.parse('${local.basedir}mind_map_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the D1 map area matches its golden and board D1 within tolerance',
    (tester) async {
      // Board D1's map area: x269-1440, y61-900 (pack 359).
      const area = Rect.fromLTWH(269, 61, 1171, 839);
      final h = await pumpMindMap(
        tester,
        workspace: false,
        realFonts: true,
        surfaceSize: area.size,
      );
      expect(h.view, findsOneWidget);
      h.map.select(const [2, 0]);
      // D1 draws the map at 90% with the central card's top-left at
      // (730.74, 465.70) (pack 357's D1 test).
      final canvas = h.canvasRect;
      h.viewportApi.set(
        MindMapViewport(
          offset: const Offset(730.74, 465.70) - area.topLeft - canvas.topLeft,
          zoom: 0.9,
        ),
      );
      await h.settle();
      expect(h.viewport!.zoom, 0.9);
      expect(h.textUnder(h.byKey('mind-map-zoom-label')), '90%');

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_d1.png'),
      );
      final percent = await _mismatch(
        tester,
        h,
        'D1-balanced-layout-node-selected',
        Offset.zero & area.size,
        area,
      );
      expect(percent, lessThanOrEqualTo(6.0), reason: 'D1 mismatch');
    },
  );

  testWidgets(
    'the D3-14 Text badge and tooltip match the golden and the board within tolerance',
    (tester) async {
      final h = await pumpMindMap(
        tester,
        body: _offMapBody,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(600, 340),
      );
      final badge = find.byKey(const Key('mind-map-text-badge'));
      expect(badge, findsOneWidget);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(badge));
      await tester.pump(const Duration(seconds: 2));
      await h.settle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_d3_14.png'),
      );
      // The chip (D3-14: 224,58 58x22) and the tooltip card below it, 8
      // under the chip and left-aligned to it (151,99 292x97).
      final chip = tester.getRect(badge);
      final chipMiss = await _mismatch(
        tester,
        h,
        'D3-14-text-badge',
        chip,
        const Rect.fromLTWH(224, 57, 58, 22),
      );
      final tipMiss = await _mismatch(
        tester,
        h,
        'D3-14-text-badge',
        Rect.fromLTWH(chip.left, chip.bottom + 8, 292, 97),
        const Rect.fromLTWH(151, 99, 292, 97),
      );
      expect(chip.width, closeTo(58, 1), reason: 'the board chip is 58 wide');
      expect(chip.height, closeTo(22, 0.5), reason: 'and 22 high');
      final chipInk = await _inkOffset(
        tester,
        h,
        'D3-14-text-badge',
        chip,
        const Rect.fromLTWH(224, 57, 58, 22),
        inset: 2,
      );
      final tipInk = await _inkOffset(
        tester,
        h,
        'D3-14-text-badge',
        Rect.fromLTWH(chip.left, chip.bottom + 8, 292, 97),
        const Rect.fromLTWH(151, 99, 292, 97),
        inset: 12,
      );
      expect(chipMiss, lessThanOrEqualTo(20.0), reason: 'D3-14 chip');
      expect(tipMiss, lessThanOrEqualTo(15.0), reason: 'D3-14 tooltip');
      expect(chipInk, lessThanOrEqualTo(_inkBound), reason: 'D3-14 chip ink');
      expect(tipInk, lessThanOrEqualTo(_inkBound), reason: 'D3-14 tooltip ink');
    },
  );

  testWidgets(
    'the D3-15 Map and Text toggle in Text view matches the golden and the board within tolerance',
    (tester) async {
      final h = await pumpMindMap(
        tester,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(600, 340),
      );
      expect(h.view, findsOneWidget);
      h
              .read(
                mindMapViewModeProvider(const NoteTab(mindMapPumpId).tabId)
                    .notifier,
              )
              .state =
          MindMapViewMode.text;
      await h.settle();
      final map = find.byKey(const Key('mind-map-mode-map'));
      final text = find.byKey(const Key('mind-map-mode-text'));
      expect(map, findsOneWidget);
      expect(h.view, findsNothing);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_d3_15.png'),
      );
      // The group (D3-15: 457,9 128x26) is the two segments, inset 3.
      final group = tester
          .getRect(map)
          .expandToInclude(tester.getRect(text))
          .inflate(3);
      final percent = await _mismatch(
        tester,
        h,
        'D3-15-map-text-toggle',
        group,
        const Rect.fromLTWH(457, 9, 128, 26),
      );
      final ink = await _inkOffset(
        tester,
        h,
        'D3-15-map-text-toggle',
        group,
        const Rect.fromLTWH(457, 9, 128, 26),
        inset: 4,
      );
      expect(percent, lessThanOrEqualTo(15.0), reason: 'D3-15 toggle');
      expect(ink, lessThanOrEqualTo(_inkBound), reason: 'D3-15 toggle ink');
    },
  );

  testWidgets(
    'the D3-17 conflict banner matches the golden and the board within tolerance',
    (tester) async {
      final h = await pumpMindMap(
        tester,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(600, 340),
      );
      final stored = lisbonBody(ginjinha: false);
      const at = '- Eat & drink\n';
      wi366ForeignWrite(
        h.db,
        mindMapPumpId,
        version: 4,
        body: stored.replaceFirst(at, '$at  Try the bifanas too.\n'),
      );
      h.editor.onContentChanged(
        stored.replaceFirst(at, '$at  Book a table for Friday.\n'),
      );
      await h.fireDebounce();
      await h.settle();
      expect(h.editorState.status, SaveStatus.conflict);
      final banner = find.byKey(const Key('mind-map-conflict-banner'));
      expect(banner, findsOneWidget);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_d3_17.png'),
      );
      // D3-17's banner: 17,49 568x96 (16 in from each side of a 600 wide
      // map area).
      final percent = await _mismatch(
        tester,
        h,
        'D3-17-conflict',
        tester.getRect(banner),
        const Rect.fromLTWH(17, 49, 568, 96),
      );
      expect(percent, lessThanOrEqualTo(15.0), reason: 'D3-17 banner');
    },
  );

  testWidgets(
    'the D3-17 conflict banner lays out its text and buttons as board D3-17 does',
    (tester) async {
      // The banner sits over the map, whose nodes show through it in the
      // golden above; a one node map keeps them away from the banner, so
      // the ink is the banner's own.
      const body = '- Eat & drink\n';
      final h = await pumpMindMap(
        tester,
        body: body,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(600, 340),
      );
      wi366ForeignWrite(
        h.db,
        mindMapPumpId,
        version: 4,
        body: '- Eat & drink\n  Try the bifanas too.\n',
      );
      h.editor.onContentChanged('- Eat & drink\n  Book a table for Friday.\n');
      await h.fireDebounce();
      await h.settle();
      expect(h.editorState.status, SaveStatus.conflict);
      final banner = find.byKey(const Key('mind-map-conflict-banner'));
      expect(banner, findsOneWidget);
      expect(tester.getSize(banner).width, closeTo(568, 0.5));
      expect(tester.getSize(banner).height, closeTo(96.13, 0.5));
      final ink = await _inkOffset(
        tester,
        h,
        'D3-17-conflict',
        tester.getRect(banner),
        const Rect.fromLTWH(17, 49, 568, 96),
        inset: 6,
      );
      expect(ink, lessThanOrEqualTo(_inkBound), reason: 'D3-17 banner ink');
    },
  );
}
