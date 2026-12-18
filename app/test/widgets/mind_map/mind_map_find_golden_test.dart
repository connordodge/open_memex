// WI #376 AC 17 (Spec #349 R40-R42; design pack
// design/348-mind-maps/packs/376.md, boards D3 cell 12 `Find in map` and
// cell 13 `Find · folded match`): goldens of the desktop Map view with the
// Find bar open, in the fonts and Lucide icons the app ships.
//
// Board geometry (sketch-spec, cell coordinates): the bar is 330x42 at
// (255,37), so the board's map area starts 12 above it at y 25 (pack: the
// bar sits 12 below the top bar) and ends at the caption strip (y 280; the
// cell 13 hint's bottom, 264, is 16 above it as the pack places it). The
// map is drawn at zoom 0.7928 (cell 12, central card top-left at
// (28.81,162.61)) and 0.7338 (cell 13, (65.70,164.19)); bar and hint at 1x.
// Each test pumps the Map view with a 600x255 map area, sets the board's
// viewport and compares the map area (x 1-599, the cell's 1 px frame
// excluded) with the board's x1-599, y25-279.
//
// Each test pins the app's rendering with `matchesGoldenFile` (the
// implementer writes the goldens with `flutter test --update-goldens
// test/widgets/mind_map/mind_map_find_golden_test.dart`; the comparator
// allows 0.5% for antialiasing across machines) and counts the pixels that
// differ from the board by more than 24/255 in a channel (pack 357's
// measure), printing a `WI376 mismatch` line for the PR body. As A3 AC23
// and L-C2-Q2 did, the board check lays the map out with the board's text
// widths (`mindMapMeasurerOverrideProvider`, the shipped fonts' heights) and
// a second check in the shipped fonts is held to [_realFontBound] (the
// shipped Inter Tight runs narrower than the Sketch export, shifting every
// card right of the central one). The map alone (Find closed, bar's rect
// left out) already differs from the board by 3.50% on cell 12 and 3.96% on
// cell 13 (A3's painter and board cell 13's folded card width), so the
// board check is held to [_boardBound] and Find's own share (open minus
// closed, bar left out) to [_findShareBound]. The cells draw no zoom and
// undo cluster, so its rect (and 12 px round it) is left out of the count.
// The bar's ink box, which text antialiasing does not move, must lie within
// 3 px of the board's.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts. Invented note text only.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/find_in_note_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_cluster.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/mind_map_pump.dart';
import '../../support/token_store_fakes.dart';

const _packDir = '../design/348-mind-maps/packs/376';

/// The board's map area in cell coordinates, the 1 px frame excluded.
const _boardArea = Rect.fromLTWH(1, 25, 598, 254);

/// The app's map area size for both cells.
const _area = Size(600, 255);

/// The bound (%) for the shipped-font checks (lead ruling L-C6-Q3: 9%;
/// the map alone measured 6.1% on cell 12 and 4.7% on cell 13 with Find
/// open; see the header).
const _realFontBound = 9.0;

/// The bound (%) for the board-width checks over the whole map area, bar
/// included. The board's map alone, with the bar's rect left out, already
/// measures 3.50% (cell 12) and 3.96% (cell 13): A3's painter draws the find
/// outline about 1 px closer than the board does, and board cell 13 keeps
/// Miradouros at its folded card width. Find itself is held to
/// [_findShareBound] on top of that. Pack 357 asked for 3%; lead ruling
/// L-C6-Q3 set 5% (3.82% on cell 12 and 4.25% on cell 13 measured).
const _boardBound = 5.0;

/// The most (percentage points) that opening Find may add to the board
/// mismatch of the map alone (bar and zoom cluster left out of both counts).
const _findShareBound = 0.5;

/// The board's bar rect (cell coordinates).
const _boardBar = Rect.fromLTWH(255, 37, 330, 42);

/// Board D3 cell 12's map (Right layout): `belém` 1 of 2, Belém bakery
/// (0.0.1) current, Belém Tower (1.0) the other match.
const _cell12Body =
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '- See\n'
    '  - Belém Tower\n'
    '  - Tram 28\n';

/// Board D3 cell 13's map (Right layout): Miradouros folded, `graça` 1 of 1
/// inside it.
const _cell13Body =
    '- See\n'
    '  - Tram 28\n'
    '  - Miradouros\n'
    '    - Santa Luzia\n'
    '    - Senhora do Monte\n'
    '    - Graça\n'
    '    - Portas do Sol\n';

class _Wi376TolerantComparator extends LocalFileComparator {
  _Wi376TolerantComparator(super.testFile, this.tolerance);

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
    // The raw decoded pixels, cropped by hand: drawImageRect re-encodes the
    // image and shifts dark colours (surface2 17,21,26 comes back 9,13,19).
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    final full = data!.buffer.asUint8List();
    final stride = frame.image.width;
    final w = rect.width.round();
    final h = rect.height.round();
    final x0 = rect.left.round();
    final y0 = rect.top.round();
    final out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      final from = 4 * ((y0 + y) * stride + x0);
      out.setRange(4 * y * w, 4 * (y + 1) * w, full, from);
    }
    frame.image.dispose();
    codec.dispose();
    return out;
  });
  return bytes!;
}

/// The percentage of pixels of the app's [app] region and the board's
/// [boardRect] (same size) that differ by more than 24/255 in a channel,
/// pixels inside [masks] (global rects) left out of the count.
Future<double> _mismatch(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Rect app,
  Rect boardRect, {
  List<Rect> masks = const [],
}) async {
  final size = Size(
    boardRect.width.roundToDouble(),
    boardRect.height.roundToDouble(),
  );
  final mine = await h.pixels(app.topLeft & size);
  final theirs = await _boardPixels(tester, board, boardRect.topLeft & size);
  expect(mine.length, theirs.length, reason: '$board region sizes');
  final w = size.width.round();
  var differing = 0;
  var counted = 0;
  for (var i = 0; i < mine.length; i += 4) {
    final p = app.topLeft + Offset((i ~/ 4 % w) + 0.5, (i ~/ 4 ~/ w) + 0.5);
    if (masks.any((m) => m.contains(p))) continue;
    counted++;
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  final percent = 100 * differing / counted;
  // ignore: avoid_print
  print('WI376 mismatch $board: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// The box of the pixels in [rgba] (a [size] region) that differ from the
/// region's most common colour, [inset] px at every edge ignored.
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

/// The largest edge difference (px) between the ink box of the app's
/// [app] region and board [board]'s [boardRect] (same size).
Future<double> _inkOffset(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Rect app,
  Rect boardRect,
) async {
  final size = boardRect.size;
  final mine = _inkBounds(await h.pixels(app.topLeft & size), size);
  final theirs = _inkBounds(await _boardPixels(tester, board, boardRect), size);
  final offset = [
    (mine.left - theirs.left).abs(),
    (mine.top - theirs.top).abs(),
    (mine.right - theirs.right).abs(),
    (mine.bottom - theirs.bottom).abs(),
  ].reduce(math.max);
  // ignore: avoid_print
  print('WI376 ink $board: app $mine board $theirs offset $offset px');
  return offset;
}

/// Board text widths at 100% (card width over the cell's zoom, less the
/// role's two pads: central 26.8, main branch and node 13; Miradouros from
/// its text layer, as its board card keeps a folded card's width).
const _cell12Widths = {
  'Trip to Lisbon': 131.04,
  'Eat & drink': 91.90,
  'Pastéis de nata': 109.18,
  'Manteigaria': 79.50,
  'Belém bakery': 86.90,
  'See': 23.55,
  'Belém Tower': 79.50,
  'Tram 28': 49.83,
};
const _cell13Widths = {
  'Trip to Lisbon': 131.22,
  'See': 23.61,
  'Tram 28': 49.89,
  'Miradouros': 69.50,
  'Santa Luzia': 79.60,
  'Senhora do Monte': 116.70,
  'Graça': 35.09,
  'Portas do Sol': 94.51,
};

/// The Map view's measurer with [widths] for the texts it names and the
/// shipped fonts' heights (and widths for any other text).
Override _boardMeasurer(Map<String, double> widths) =>
    mindMapMeasurerOverrideProvider.overrideWithValue((scaler) {
      final real = mindMapTextMeasurer(
        MindMapMetrics.desktop,
        textScaler: scaler,
      );
      return MindMapMeasurer((text, role) {
        final size = real.measure(text, role);
        final width = widths[text];
        return width == null ? size : Size(scaler.scale(width), size.height);
      });
    });

/// Pumps the Map view alone with [body] in Right layout ([collapsed]
/// folded) and a [_area] map area; [widths]: board text widths (null: the
/// shipped fonts' own).
Future<MindMapHarness> _pumpCell(
  WidgetTester tester,
  String body, {
  List<List<String>> collapsed = const [],
  Map<String, double>? widths,
}) async {
  const probe = Size(600, 480);
  // The D3 cells predate #360's key-hint strip and draw none, so the cells
  // pump with its stored flag set: the folded-match hint then sits 16 above
  // the status bar, as on the board (pack 376: 12 above the strip only
  // while it shows).
  SharedPreferences.setMockInitialValues({
    'memex.mind_map_key_hints_hidden': true,
  });
  final settings = await loadSettingsKeepingPickedBinary();
  final h = await pumpMindMap(
    tester,
    body: body,
    viewState: MindMapViewState(
      layout: MindMapLayoutStyle.right,
      collapsed: collapsed,
    ),
    workspace: false,
    realFonts: true,
    surfaceSize: probe,
    overrides: [
      settingsProvider.overrideWith((_) => settings),
      if (widths != null) _boardMeasurer(widths),
    ],
  );
  expect(h.view, findsOneWidget);
  final chrome = probe.height - h.canvasRect.height;
  tester.view.physicalSize = Size(_area.width, chrome + _area.height);
  await h.settle();
  expect(h.canvasRect.width, closeTo(_area.width, 0.01));
  expect(h.canvasRect.height, closeTo(_area.height, 0.01));
  return h;
}

/// Opens Find on [query] through the menu's `show`.
Future<void> _find(WidgetTester tester, MindMapHarness h, String query) async {
  h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.show);
  await h.settle();
  final field = find.descendant(
    of: find.byKey(const Key('mind-map-find-field')),
    matching: find.byType(EditableText),
    matchRoot: true,
  );
  expect(field, findsOneWidget, reason: 'the Find field shows');
  await tester.enterText(field, query);
  await h.settle();
}

/// Sets the board's viewport: central card top-left at [central] (cell
/// coordinates) and [zoom].
Future<void> _boardViewport(
  MindMapHarness h,
  Offset central,
  double zoom,
) async {
  h.viewportApi.set(
    MindMapViewport(offset: central - Offset(0, _boardArea.top), zoom: zoom),
  );
  await h.settle();
  expect(h.viewport!.zoom, closeTo(zoom, 1e-9));
}

/// The zoom and undo cluster (A5), which the D3 cells do not draw: left out
/// of the board count.
List<Rect> _clusterMask(WidgetTester tester) => [
  tester.getRect(find.byType(MindMapCluster)).inflate(12),
];

/// The app's map area region matching [_boardArea].
Rect _appArea(MindMapHarness h) => Rect.fromLTWH(
  h.canvasRect.left + 1,
  h.canvasRect.top,
  _boardArea.width,
  _boardArea.height,
);

/// Board D3 cell 12: `belém` 1 of 2 at zoom 0.7928.
Future<MindMapHarness> _cell12(
  WidgetTester tester, {
  Map<String, double>? widths,
}) async {
  final h = await _pumpCell(tester, _cell12Body, widths: widths);
  await _find(tester, h, 'belém');
  expect(_counter(tester), '1 of 2');
  await _boardViewport(h, const Offset(28.81, 162.61), 0.7928);
  return h;
}

/// Board D3 cell 13: `graça` 1 of 1 under the folded Miradouros, at zoom
/// 0.7338.
Future<MindMapHarness> _cell13(
  WidgetTester tester, {
  Map<String, double>? widths,
}) async {
  final h = await _pumpCell(
    tester,
    _cell13Body,
    widths: widths,
    collapsed: const [
      ['See', 'Miradouros'],
    ],
  );
  expect(h.node('0.1.2'), findsNothing, reason: 'Graça starts folded');
  await _find(tester, h, 'graça');
  expect(_counter(tester), '1 of 1');
  expect(h.node('0.1.2'), findsOneWidget, reason: 'opened for find');
  await _boardViewport(h, const Offset(65.70, 164.19), 0.7338);
  return h;
}

/// The bar's rect in the app, from the board's cell coordinates.
Rect _appBar(MindMapHarness h) =>
    _boardBar.shift(_appArea(h).topLeft - _boardArea.topLeft);

/// How many percentage points opening Find adds to the board mismatch of the
/// map alone: the count with Find open, the zoom cluster and the bar's rect
/// left out, minus the count after the close button closes it and [reset]
/// restores the board's viewport.
Future<double> _findShare(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Future<void> Function() reset,
) async {
  final masks = [..._clusterMask(tester), _appBar(h)];
  final open = await _mismatch(
    tester,
    h,
    board,
    _appArea(h),
    _boardArea,
    masks: masks,
  );
  await tester.tap(find.byKey(const Key('mind-map-find-close')));
  await h.settle();
  expect(find.byKey(const Key('mind-map-find-bar')), findsNothing);
  await reset();
  final closed = await _mismatch(
    tester,
    h,
    board,
    _appArea(h),
    _boardArea,
    masks: masks,
  );
  // ignore: avoid_print
  print('WI376 find share $board: open $open closed $closed');
  return open - closed;
}

String _counter(WidgetTester tester) => [
  for (final e
      in find
          .descendant(
            of: find.byKey(const Key('mind-map-find-counter')),
            matching: find.byType(RichText),
            matchRoot: true,
          )
          .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join().trim();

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
    goldenFileComparator = _Wi376TolerantComparator(
      Uri.parse('${local.basedir}mind_map_find_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the D3 cell 12 Find in map matches its golden and the board within 5 percent',
    (tester) async {
      final h = await _cell12(tester, widths: _cell12Widths);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_find_d3_12.png'),
      );
      final percent = await _mismatch(
        tester,
        h,
        'D3-12-find-in-map',
        _appArea(h),
        _boardArea,
        masks: _clusterMask(tester),
      );
      final bar = tester.getRect(find.byKey(const Key('mind-map-find-bar')));
      expect(bar.width, closeTo(_boardBar.width, 0.5));
      expect(bar.height, closeTo(_boardBar.height, 0.5));
      final ink = await _inkOffset(
        tester,
        h,
        'D3-12-find-in-map',
        bar,
        _boardBar,
      );
      expect(percent, lessThanOrEqualTo(_boardBound), reason: 'D3-12');
      expect(ink, lessThanOrEqualTo(3.0), reason: 'D3-12 bar ink');
      final share = await _findShare(
        tester,
        h,
        'D3-12-find-in-map',
        () => _boardViewport(h, const Offset(28.81, 162.61), 0.7928),
      );
      expect(share, lessThanOrEqualTo(_findShareBound), reason: 'D3-12 share');
    },
  );

  testWidgets(
    'the D3 cell 12 Find in map in the shipped fonts stays within the real-font bound',
    (tester) async {
      final h = await _cell12(tester);
      final percent = await _mismatch(
        tester,
        h,
        'D3-12-find-in-map',
        _appArea(h),
        _boardArea,
        masks: _clusterMask(tester),
      );
      expect(percent, lessThanOrEqualTo(_realFontBound), reason: 'D3-12');
    },
  );

  testWidgets(
    'the D3 cell 13 folded match in the shipped fonts stays within the real-font bound',
    (tester) async {
      final h = await _cell13(tester);
      final percent = await _mismatch(
        tester,
        h,
        'D3-13-find-folded-match',
        _appArea(h),
        _boardArea,
        masks: _clusterMask(tester),
      );
      expect(percent, lessThanOrEqualTo(_realFontBound), reason: 'D3-13');
    },
  );

  testWidgets(
    'the D3 cell 13 folded match matches its golden and the board within 5 percent',
    (tester) async {
      final h = await _cell13(tester, widths: _cell13Widths);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mind_map_find_d3_13.png'),
      );
      final percent = await _mismatch(
        tester,
        h,
        'D3-13-find-folded-match',
        _appArea(h),
        _boardArea,
        masks: _clusterMask(tester),
      );
      final bar = tester.getRect(find.byKey(const Key('mind-map-find-bar')));
      final ink = await _inkOffset(
        tester,
        h,
        'D3-13-find-folded-match',
        bar,
        _boardBar,
      );
      // The hint: glyph at x 17, text at x 34, 16 above the map area's bottom.
      final hint = tester.getRect(find.byKey(const Key('mind-map-find-hint')));
      expect(hint.left - h.canvasRect.left, closeTo(17, 1.5));
      expect(h.canvasRect.bottom - hint.bottom, closeTo(16, 1.5));
      expect(percent, lessThanOrEqualTo(_boardBound), reason: 'D3-13');
      expect(ink, lessThanOrEqualTo(3.0), reason: 'D3-13 bar ink');
      final share = await _findShare(
        tester,
        h,
        'D3-13-find-folded-match',
        () => _boardViewport(h, const Offset(65.70, 164.19), 0.7338),
      );
      expect(share, lessThanOrEqualTo(_findShareBound), reason: 'D3-13 share');
    },
  );
}
