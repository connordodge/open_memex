// WI #361 AC 20 (Spec #349; design pack design/348-mind-maps/packs/361.md):
// goldens of the desktop entry points against boards D3-01 (the new map's
// central node in edit mode and its hint), FA2 (the central node with
// `Trip to Lisbon` typed), D3-18 (the Mind maps section with no maps) and
// D3-19 (the Command palette's `New mind map` row), in the fonts and Lucide
// icons the app ships, at text scale 1.
//
// Each test pins the app's rendering with `matchesGoldenFile` (the
// implementer writes the goldens with `flutter test --update-goldens
// test/widgets/mind_map/new_mind_map_golden_test.dart`; the comparator
// allows 0.5% for antialiasing across machines) and compares a region with
// the board PNG: a pixel differs when a channel differs by more than
// 24/255, as pack 357 counts. The pack's tolerance is 3% (pack 361, "Golden
// tolerance", citing 357.md). The app's chrome around each component is
// not the board's (D3 cells are vignettes; FA2 has the macOS title bar), so
// each region is anchored on the component itself and registered within
// [_slack] px (the smallest mismatch over those offsets; the offset found
// is printed), and the component's own size is pinned separately. Each
// prints a `WI361 mismatch` line for the PR body.
//
// Per-board bounds (lead ruling #361 Q5, as #359 Q3 and #362 Q1): D3-01
// keeps the pack's 3%. FA2 (6%) and D3-18 (5%) are text crops whose
// residual is glyph and text rasterization (Sketch draws Pixel Operator
// 1-2 px lower than Flutter); their layout stays pinned within 1 px.
// D3-19 (11%) adds #77's accent highlight on the matched `New`, which the
// board does not draw, on top of that rasterization. No other board gets
// these bounds.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart';
import 'package:open_memex_app/src/widgets/command_palette/palette_row.dart';

import '../../support/mind_map_entry_rig.dart';

const _packDir = '../design/348-mind-maps/packs/361';

/// The pack's golden tolerance, in percent of the region's pixels.
const _tolerance = 3.0;

/// Lead ruling Q5: FA2's bound (text and glyph rasterization).
const _toleranceFa2 = 6.0;

/// Lead ruling Q5: D3-18's bound (text and glyph rasterization).
const _toleranceD318 = 5.0;

/// Lead ruling Q5: D3-19's bound (rasterization plus #77's accent
/// highlight on the matched text).
const _toleranceD319 = 11.0;

/// How far (px) a region may be registered against the board.
const _slack = 4;

class _Wi361TolerantComparator extends LocalFileComparator {
  _Wi361TolerantComparator(super.testFile, this.tolerance);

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

/// [r] moved to whole pixels.
Rect _whole(Rect r) => Rect.fromLTWH(
  r.left.roundToDouble(),
  r.top.roundToDouble(),
  r.width.roundToDouble(),
  r.height.roundToDouble(),
);

/// The smallest percentage of differing pixels (a channel off by more than
/// 24/255) between board [board]'s [boardRect] and the same-size app region
/// at [app]'s top-left moved by up to [_slack] px each way.
Future<double> _mismatch(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Rect app,
  Rect boardRect,
) async {
  final theirsRect = _whole(boardRect);
  final w = theirsRect.width.round();
  final hgt = theirsRect.height.round();
  final mineRect = _whole(
    Rect.fromLTWH(app.left, app.top, theirsRect.width, theirsRect.height),
  ).inflate(_slack.toDouble());
  final mine = await h.pixels(mineRect);
  final theirs = await _boardPixels(tester, board, theirsRect);
  final mw = w + 2 * _slack;
  var best = double.infinity;
  var bestAt = Offset.zero;
  for (var oy = 0; oy <= 2 * _slack; oy++) {
    for (var ox = 0; ox <= 2 * _slack; ox++) {
      var differing = 0;
      for (var y = 0; y < hgt; y++) {
        for (var x = 0; x < w; x++) {
          final t = 4 * (y * w + x);
          final m = 4 * ((y + oy) * mw + (x + ox));
          for (var k = 0; k < 3; k++) {
            if ((mine[m + k] - theirs[t + k]).abs() > 24) {
              differing++;
              break;
            }
          }
        }
      }
      final percent = 100 * differing / (w * hgt);
      if (percent < best) {
        best = percent;
        bestAt = Offset((ox - _slack).toDouble(), (oy - _slack).toDouble());
      }
    }
  }
  // ignore: avoid_print
  print(
    'WI361 mismatch $board: ${best.toStringAsFixed(2)}% '
    '(registered at $bestAt)',
  );
  return best;
}

/// The workspace at text scale 1 (the pump draws it at 0.5 for the test
/// font) in the bundled fonts.
Future<(MindMapHarness, Wi361Add)> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
}) async {
  final pumped = await pumpWi361(tester, realFonts: true, surfaceSize: size);
  tester.platformDispatcher.textScaleFactorTestValue = 1.0;
  await pumped.$1.settle();
  return pumped;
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
    goldenFileComparator = _Wi361TolerantComparator(
      Uri.parse('${local.basedir}new_mind_map_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the new map central node and its hint match the golden and board D3-01 within tolerance',
    (tester) async {
      final (h, _) = await _pump(tester);
      await h.tapNew();
      expect(h.onVirtualMap, isTrue);
      expect(h.editField, findsOneWidget);

      final card = h.rectOf('c');
      expect(card.width, closeTo(184.8, 1), reason: 'pack: 184.8 x 54');
      expect(card.height, closeTo(54, 0.5));
      final canvas = h.canvasRect;
      expect(card.center.dx, closeTo(canvas.center.dx, 1.5), reason: 'FA1');
      expect(card.center.dy, closeTo(canvas.center.dy, 1.5));
      final hint = find.textContaining('type the idea', findRichText: true);
      expect(hint, findsOneWidget);
      expect(
        tester.getRect(hint).center.dx,
        closeTo(card.center.dx, 1.5),
        reason: 'centred under the card',
      );
      expect(
        tester.getRect(hint).top - card.bottom,
        closeTo(22, 3),
        reason: '22 below the card',
      );

      await expectLater(
        h.canvas,
        matchesGoldenFile('goldens/new_mind_map_d3_01.png'),
      );
      // D3-01: the card's centre is (301, 148); the region runs from 21
      // above the card to under the hint.
      final percent = await _mismatch(
        tester,
        h,
        'D3-01-new-map',
        Rect.fromCenter(
          center: card.center + const Offset(0, 17),
          width: 400,
          height: 130,
        ),
        const Rect.fromLTWH(101, 100, 400, 130),
      );
      expect(percent, lessThanOrEqualTo(_tolerance), reason: 'D3-01');
    },
  );

  testWidgets(
    'the central node with Trip to Lisbon typed matches the golden and board FA2 within tolerance',
    (tester) async {
      final (h, _) = await _pump(tester);
      await h.tapNew();
      await h.typeTitle(wi361Title);

      final card = h.rectOf('c');
      expect(card.width, closeTo(184.8, 1.5), reason: 'text 132 + 2 x 26.8');
      expect(card.height, closeTo(54, 0.5));
      final canvas = h.canvasRect;
      expect(card.center.dx, closeTo(canvas.center.dx, 1.5));
      expect(card.center.dy, closeTo(canvas.center.dy, 1.5));

      await expectLater(
        h.canvas,
        matchesGoldenFile('goldens/new_mind_map_fa2.png'),
      );
      // FA2: the card spans x762.5-947.5, y463-517 (centre 855, 490).
      final percent = await _mismatch(
        tester,
        h,
        'FA2-flow-a2-centre-typed',
        Rect.fromCenter(center: card.center, width: 226, height: 94),
        Rect.fromCenter(center: const Offset(855, 490), width: 226, height: 94),
      );
      expect(percent, lessThanOrEqualTo(_toleranceFa2), reason: 'FA2');
    },
  );

  testWidgets(
    'the empty mind maps section matches the golden and board D3-18 within tolerance',
    (tester) async {
      final (h, _) = await _pump(tester);
      await h.dropMaps();
      expect(h.mindMapsHeader, findsOneWidget);
      final header = tester.getRect(h.mindMapsHeader);
      // D3-18's panel is the 270 wide sidebar at x17: the rule over the
      // header at y116 (15 above the header, so the header starts at 132),
      // the link row ending near y217.
      final region = Rect.fromLTWH(0, header.top - 20, 268, 116);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/new_mind_map_d3_18.png'),
      );
      final percent = await _mismatch(
        tester,
        h,
        'D3-18-sidebar-no-maps',
        region,
        const Rect.fromLTWH(17, 112, 268, 116),
      );
      expect(percent, lessThanOrEqualTo(_toleranceD318), reason: 'D3-18');
    },
  );

  testWidgets(
    'the palette New mind map row matches the golden and board D3-19 within tolerance',
    (tester) async {
      final (h, _) = await _pump(tester);
      await h.openPalette();
      await tester.enterText(find.byKey(PaletteKeys.input), 'new');
      await h.settle();

      Finder rowOf(PaletteCommand c) => find.byKey(
        PaletteKeys.row(PaletteItemId(PaletteItemKind.command, c.name)),
      );
      final note = rowOf(PaletteCommand.newNote);
      final map = rowOf(PaletteCommand.newMindMap);
      final canvas = rowOf(PaletteCommand.newCanvas);
      expect(map, findsOneWidget);
      // Typed `new` keeps #77 fuzzy ranking (lead Q4): New note, New
      // canvas, New mind map. The board draws the pack order; the region is
      // anchored on the map row wherever it lands.
      expect(
        tester.getRect(note).top,
        lessThan(tester.getRect(canvas).top),
        reason: 'New note, New canvas, New mind map',
      );
      expect(tester.getRect(canvas).top, lessThan(tester.getRect(map).top));

      // Select the row (the board highlights it).
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(map));
      await h.settle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/new_mind_map_d3_19.png'),
      );
      // D3-19's highlighted row: x68-536, y151-183; its glyph and label.
      final row = tester.getRect(map);
      final percent = await _mismatch(
        tester,
        h,
        'D3-19-command-palette',
        Rect.fromLTWH(row.left, row.top, 200, 32),
        const Rect.fromLTWH(68, 151, 200, 32),
      );
      expect(percent, lessThanOrEqualTo(_toleranceD319), reason: 'D3-19');
    },
  );
}
