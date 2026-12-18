// WI #375 AC20 (Spec #349; design pack design/348-mind-maps/packs/375.md):
// goldens of the desktop map mid-drag for board cells D3-03 (move into),
// D3-04 (between), D3-05 (switch side), D3-06 (refused) and D3-07 (release
// to cancel), at the cell size (600x340) in the fonts and Lucide icons the
// app ships.
//
// Each cell is rebuilt from what it draws: its branches as the note body,
// its layout and folds, its zoom (the central card's height over 54) and the
// central card where the cell puts it; then the drag runs to the outcome the
// cell names. The pill, the marks, the dimmed branch and the ghost are
// asserted as behaviour, the rendering is pinned with `matchesGoldenFile`
// (write them with `flutter test --update-goldens
// test/widgets/mind_map/mind_map_drag_golden_test.dart`; 0.5% across
// machines).
//
// Board check (L-C5-Q1 update, pack 357's 3%): as A3 AC23 / L-C2-Q2 and
// #376's cells did, each cell lays the map out with the board's text widths
// at the shipped fonts' heights (`mindMapMeasurerOverrideProvider`; the
// widths are each board card's width over the cell's zoom less the card's
// own padding, icon and badge) and compares the map area (x 1-599, y 25-279
// of the cell; the title above and the caption strip below are the board's
// own annotations) with the board's by pack 357's measure (a channel delta
// over 24/255). What the boards place freely is left out, as the phone
// goldens do: the ghost with its `0 14 30` shadow and the board's pointer
// arrow, and the pill with its `0 8 20` shadow, each at the board's place and
// at the app's (the boards' pointers are not over the targets they name,
// and the pill follows the target), and the zoom and undo cluster (A5) the
// cells do not draw. Each cell asserts at most [_boardBound] and prints a
// `WI375 mismatch` line for the PR body.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_cluster.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/mind_map_drag_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/token_store_fakes.dart';
import '../../support/wi375_board.dart';

/// The board's map area in cell coordinates, the 1 px frame excluded.
const _boardArea = Rect.fromLTWH(1, 25, 598, 254);

/// The app's map area size for every cell.
const _area = Size(600, 255);

/// The bound (%) of the board check (pack 357).
const _boardBound = 3.0;

/// Board text widths at 100%: each board card's width over its cell's zoom,
/// less the card's padding, note marker, fold badge and task box (the app's
/// own layout then turns them back into the board's card widths).
const _boardWidths = {
  'Trip to Lisbon': 131.2,
  'Where to stay': 109.1,
  'Book by Friday': 101.9,
  'Eat & drink': 92.0,
  'Pastéis de nata': 109.3,
  'Time Out Market': 109.3,
  'See': 23.6,
  'Tram 28': 50.9,
  'Belém Tower': 79.6,
  'Miradouros': 69.6,
  'Getting there': 109.1,
  'Day trips': 72.3,
  'Manteigaria': 79.6,
};

/// The Map view's measurer with [_boardWidths] for the texts it names and
/// the shipped fonts' heights (and widths for any other text).
Override _boardMeasurer() => mindMapMeasurerOverrideProvider.overrideWithValue((
  scaler,
) {
  final real = mindMapTextMeasurer(MindMapMetrics.desktop, textScaler: scaler);
  return MindMapMeasurer((text, role) {
    final size = real.measure(text, role);
    final width = _boardWidths[text];
    return width == null ? size : Size(scaler.scale(width), size.height);
  });
});
const _stayAndEat =
    '- Where to stay\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '  - Time Out Market\n';

const _see =
    '- See\n'
    '  - Tram 28\n'
    '    Go early, before the queue.\n'
    '  - Belém Tower\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '    - Sunset kiosk\n';

const _gettingThereAndDayTrips =
    '- Getting there\n'
    '- Day trips\n'
    '  - Sintra\n'
    '  - Cascais\n';

const _eat =
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '  - Time Out Market\n';

const _stayLinkAndEat =
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '  - Time Out Market\n';

/// Pumps [body] in a [_area]-sized map area, at [zoom], the central card's
/// top-left at [central] (cell coordinates).
Future<MindMapHarness> _openCell(
  WidgetTester tester, {
  required String body,
  required MindMapViewState viewState,
  required double zoom,
  required Offset central,
}) async {
  const probe = Size(600, 480);
  // The D3 cells predate #360's key-hint strip and draw none.
  SharedPreferences.setMockInitialValues({
    'memex.mind_map_key_hints_hidden': true,
  });
  final settings = await loadSettingsKeepingPickedBinary();
  final h = await pumpMindMap(
    tester,
    body: body,
    viewState: viewState,
    workspace: false,
    realFonts: true,
    surfaceSize: probe,
    overrides: [
      settingsProvider.overrideWith((_) => settings),
      _boardMeasurer(),
    ],
  );
  expect(h.view, findsOneWidget);
  final chrome = probe.height - h.canvasRect.height;
  tester.view.physicalSize = Size(_area.width, chrome + _area.height);
  await h.settle();
  expect(h.canvasRect.width, closeTo(_area.width, 0.01));
  expect(h.canvasRect.height, closeTo(_area.height, 0.01));
  final api = h.viewportApi;
  api.set(MindMapViewport(offset: h.viewport!.offset, zoom: zoom));
  await h.settle();
  final shift = _toApp(h, central) - h.rectOf('c').topLeft;
  api.set(MindMapViewport(offset: h.viewport!.offset + shift, zoom: zoom));
  await h.settle();
  expect(
    h.rectOf('c').topLeft,
    offsetMoreOrLessEquals(_toApp(h, central), epsilon: 0.5),
    reason: 'the central card where the cell draws it',
  );
  return h;
}

/// The global point of cell point [cell] (the board's map area at the app's
/// map area).
Offset _toApp(MindMapHarness h, Offset cell) =>
    cell + (h.canvasRect.topLeft - Offset(0, _boardArea.top));

/// The rect the pill's shadow (`0 8 20`) covers around [r].
Rect _pillMask(Rect r) =>
    Rect.fromLTRB(r.left - 20, r.top - 12, r.right + 20, r.bottom + 28);

/// The rect the ghost's shadow (`0 14 30`) covers around [r].
Rect _ghostMask(Rect r) =>
    Rect.fromLTRB(r.left - 30, r.top - 16, r.right + 30, r.bottom + 44);

/// Drags [dragged] to global [to], checks the pill and the ghost, checks the
/// board mismatch, pins the golden and leaves the drag cancelled.
/// [boardGhost] and [boardPill] are the board's rects in cell coordinates.
Future<void> _dragAndPin(
  WidgetTester tester,
  MindMapHarness h, {
  required String board,
  required String golden,
  required String dragged,
  required Offset to,
  required String words,
  required Rect boardGhost,
  required Rect boardPill,
}) async {
  h.expectA3(dragged, to, words);
  final p = await h.pickUp(dragged);
  await p.moveTo(to);
  await h.settle();

  expect(h.ghost, findsOneWidget);
  expect(tester.getRect(h.ghost).height, closeTo(36, 0.5));
  h.expectPill(words);
  expect(tester.getRect(h.pill).height, closeTo(30, 0.5), reason: 'h30');
  final pill = tester.getRect(h.pill);
  expect(
    h.canvasRect,
    predicate<Rect>((r) => r.deflate(8).contains(pill.topLeft)),
    reason: 'the pill stays 8 inside the map',
  );

  final app = Rect.fromLTWH(
    h.canvasRect.left + _boardArea.left,
    h.canvasRect.top,
    _boardArea.width,
    _boardArea.height,
  );
  final region = _boardArea.topLeft;
  final masks = [
    _ghostMask(boardGhost.shift(-region)),
    _pillMask(boardPill.shift(-region)),
    _ghostMask(tester.getRect(h.ghost).shift(-app.topLeft)),
    _pillMask(pill.shift(-app.topLeft)),
    tester.getRect(find.byType(MindMapCluster)).inflate(12).shift(-app.topLeft),
  ];
  final miss = await wi375Mismatch(
    tester,
    label: board,
    board: board,
    region: _boardArea,
    app: app,
    pixels: h.pixels,
    masks: masks,
  );
  expect(miss, lessThanOrEqualTo(_boardBound), reason: 'pack 357 tolerance');
  await expectLater(find.byType(MaterialApp), matchesGoldenFile(golden));
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await p.up();
  await h.settle();
}

void main() {
  wi375UseTolerantGoldens('mind_map_drag_golden_test.dart');

  testWidgets('the D3-03 move into drag matches its golden', (tester) async {
    final h = await _openCell(
      tester,
      body: _stayAndEat,
      viewState: const MindMapViewState(layout: MindMapLayoutStyle.right),
      zoom: 38.23 / 54,
      central: const Offset(27.19, 128.89),
    );
    await _dragAndPin(
      tester,
      h,
      board: 'D3-03-drag-move-into',
      golden: 'goldens/mind_map_drag_d3_03.png',
      dragged: '1.1',
      to: h.rectOf('0').center,
      words: 'Move into Where to stay',
      boardGhost: const Rect.fromLTWH(411, 69, 126.66, 36),
      boardPill: const Rect.fromLTWH(351, 25, 184.77, 30),
    );
  });

  testWidgets('the D3-04 between drag matches its golden', (tester) async {
    final h = await _openCell(
      tester,
      body: _see,
      viewState: const MindMapViewState(
        layout: MindMapLayoutStyle.right,
        collapsed: [
          ['See', 'Miradouros'],
        ],
      ),
      zoom: 44.33 / 54,
      central: const Offset(29.35, 125.84),
    );
    await _dragAndPin(
      tester,
      h,
      board: 'D3-04-drag-reorder',
      golden: 'goldens/mind_map_drag_d3_04.png',
      dragged: '0.2',
      to: h.gapPoint('0.0', '0.1'),
      words: 'Between Tram 28 and Belém Tower',
      boardGhost: const Rect.fromLTWH(443, 114, 126.64, 36),
      boardPill: const Rect.fromLTWH(173.45, 51, 255.09, 30),
    );
  });

  testWidgets('the D3-05 switch side drag matches its golden', (tester) async {
    final h = await _openCell(
      tester,
      body: _gettingThereAndDayTrips,
      viewState: const MindMapViewState(
        collapsed: [
          ['Day trips'],
        ],
      ),
      zoom: 49.32 / 54,
      central: const Offset(194.71, 127.34),
    );
    // The cell's placeholder: 120x34 at (407, 209), under Getting there.
    await _dragAndPin(
      tester,
      h,
      board: 'D3-05-drag-switch-side',
      golden: 'goldens/mind_map_drag_d3_05.png',
      dragged: '1',
      to: _toApp(h, const Offset(467, 226)),
      words: wi375ToRight,
      boardGhost: const Rect.fromLTWH(415, 213, 111.58, 36),
      boardPill: const Rect.fromLTWH(403, 255, 112.45, 30),
    );
  });

  testWidgets('the D3-06 refused drag matches its golden', (tester) async {
    final h = await _openCell(
      tester,
      body: _eat,
      viewState: const MindMapViewState(layout: MindMapLayoutStyle.right),
      zoom: 38.71 / 54,
      central: const Offset(27.36, 148.64),
    );
    await _dragAndPin(
      tester,
      h,
      board: 'D3-06-drag-refused',
      golden: 'goldens/mind_map_drag_d3_06.png',
      dragged: '0',
      to: h.rectOf('0.0.0').center,
      words: wi375Refused,
      boardGhost: const Rect.fromLTWH(409, 181, 122.45, 36),
      boardPill: const Rect.fromLTWH(197.04, 51, 207.92, 30),
    );
  });

  testWidgets('the D3-07 cancel drag matches its golden', (tester) async {
    final h = await _openCell(
      tester,
      body: _stayLinkAndEat,
      viewState: const MindMapViewState(layout: MindMapLayoutStyle.right),
      zoom: 34.01 / 54,
      central: const Offset(15.6, 130.99),
    );
    // The cell's pointer, over empty canvas right of Time Out Market.
    await _dragAndPin(
      tester,
      h,
      board: 'D3-07-drag-cancel',
      golden: 'goldens/mind_map_drag_d3_07.png',
      dragged: '1.1',
      to: _toApp(h, const Offset(464, 220)),
      words: wi375Cancel,
      boardGhost: const Rect.fromLTWH(401, 191, 126.66, 36),
      boardPill: const Rect.fromLTWH(399, 151, 140.88, 30),
    );
  });
}
