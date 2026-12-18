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
// machines) and a `WI375 mismatch` line per cell is printed for the PR body
// (pack 357's rule: a channel delta over 24/255).
//
// The board check is reported, not asserted, here: the desktop host has no
// board text-width seam on this branch (#376 adds
// `mindMapMeasurerOverrideProvider`), so the cards take the shipped font's
// widths and the boards' do not line up. The bound waits on the lead's
// ruling (red-mode question Q1); the phone goldens assert pack 357's 3%.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import '../../support/mind_map_drag_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/wi375_board.dart';

const _cell = Size(600, 340);

const _stayAndEat =
    '- Where to stay\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '  - Time Out Market\n';

const _see =
    '- See\n'
    '  - Tram 28\n'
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
    '  - [Lisbon stays](https://example.com/stays)\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '  - Time Out Market\n';

/// Pumps [body] in the cell, at [zoom], the central card's top-left at
/// [central] (cell coordinates).
Future<MindMapHarness> _openCell(
  WidgetTester tester, {
  required String body,
  required MindMapViewState viewState,
  required double zoom,
  required Offset central,
}) async {
  final h = await pumpMindMap(
    tester,
    body: body,
    viewState: viewState,
    workspace: false,
    realFonts: true,
    surfaceSize: _cell,
  );
  expect(h.view, findsOneWidget);
  final api = h.viewportApi;
  api.set(MindMapViewport(offset: h.viewport!.offset, zoom: zoom));
  await h.settle();
  final shift = central - h.rectOf('c').topLeft;
  api.set(MindMapViewport(offset: h.viewport!.offset + shift, zoom: zoom));
  await h.settle();
  expect(
    h.rectOf('c').topLeft,
    offsetMoreOrLessEquals(central, epsilon: 0.5),
    reason: 'the central card where the cell draws it',
  );
  return h;
}

/// Drags [dragged] to [to], checks the pill and the ghost, pins the golden
/// and reports the board mismatch; leaves the drag cancelled.
Future<void> _dragAndPin(
  WidgetTester tester,
  MindMapHarness h, {
  required String board,
  required String golden,
  required String dragged,
  required Offset to,
  required String words,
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
    Offset.zero & _cell,
    predicate<Rect>((r) => r.deflate(8).contains(pill.topLeft)),
    reason: 'the pill stays 8 inside the map',
  );

  await wi375Mismatch(
    tester,
    label: '$board (reported; bound per Q1)',
    board: board,
    region: Offset.zero & _cell,
    app: Offset.zero & _cell,
    pixels: h.pixels,
  );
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
      to: const Offset(467, 226),
      words: wi375ToRight,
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
      to: const Offset(464, 220),
      words: wi375Cancel,
    );
  });
}
