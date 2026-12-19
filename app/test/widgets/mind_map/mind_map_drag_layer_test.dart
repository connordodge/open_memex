// WI #375 (C5, Spec #349 R35, R36, R65, R70-R73, TD9, TD10, L31; rulings
// D2, D3, D11, D14, D14a, D16, D18; pack design/348-mind-maps/packs/375.md):
// drag and drop on the desktop Map view, through A5's pump.
//
// A press on a card body that moves 4 px or more starts a drag (below that it
// stays a click that selects). While dragging: the ghost (Key
// `mind-map-drag-ghost`, 36 high, the node text and `+N` for a branch, at
// the grab offset), the outcome pill (Key `mind-map-drop-pill`, 30 high,
// centred 14 px above the target's outline, flipped below near the top),
// the dragged branch dimmed to 0.35, edge auto-scroll (48 px band, 0 to 600
// px/s, on the app clock, no layout) and Esc to cancel. A release on a valid
// outcome runs one #356 command through #358's controller: one save, one
// undo step, the map reflowing over MindMapAnimationConfig's duration
// (instant under Reduce Motion, D18). A refusal or a cancel changes nothing.
//
// Pixel probes follow D14a: 4 px inside a card's edge at the edge's middle.
// Invented note text only.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_drag_rig.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

final _body = lisbonBody(ginjinha: false);

/// [_body] after a release of Time Out Market on the middle of Where to stay.
const _timeOutIntoStay =
    '- Getting there\n'
    '  - [x] Flights booked\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '  - [ ] Book by Friday\n'
    '  - Time Out Market\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '- See\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue at Martim Moniz.\n'
    '  - Belém Tower\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '      - Sunset kiosk\n'
    '- Day trips\n'
    '  - Sintra\n'
    '    - Pena Palace\n'
    '  - Cascais\n';

/// [_body] after Tram 28 (with its note line) moves into Book by Friday.
const _tramIntoBook =
    '- Getting there\n'
    '  - [x] Flights booked\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '  - [ ] Book by Friday\n'
    '    - Tram 28\n'
    '      Ride it early, before the queue at Martim Moniz.\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '  - Time Out Market\n'
    '- See\n'
    '  - Belém Tower\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '      - Sunset kiosk\n'
    '- Day trips\n'
    '  - Sintra\n'
    '    - Pena Palace\n'
    '  - Cascais\n';

/// [_body] after Miradouros moves between Tram 28 and Belém Tower.
const _miradourosUp =
    '- Getting there\n'
    '  - [x] Flights booked\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '  - Time Out Market\n'
    '- See\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue at Martim Moniz.\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '      - Sunset kiosk\n'
    '  - Belém Tower\n'
    '- Day trips\n'
    '  - Sintra\n'
    '    - Pena Palace\n'
    '  - Cascais\n';

/// [_body] after Cascais moves between Pastéis de nata and Time Out Market.
const _cascaisToEat =
    '- Getting there\n'
    '  - [x] Flights booked\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '  - Cascais\n'
    '  - Time Out Market\n'
    '- See\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue at Martim Moniz.\n'
    '  - Belém Tower\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '      - Sunset kiosk\n'
    '- Day trips\n'
    '  - Sintra\n'
    '    - Pena Palace\n';

/// [_body] after Day trips moves between Getting there and Where to stay.
const _dayTripsSecond =
    '- Getting there\n'
    '  - [x] Flights booked\n'
    '  - Metro from airport\n'
    '- Day trips\n'
    '  - Sintra\n'
    '    - Pena Palace\n'
    '  - Cascais\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém bakery\n'
    '  - Time Out Market\n'
    '- See\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue at Martim Moniz.\n'
    '  - Belém Tower\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n'
    '    - São Pedro de Alcântara\n'
    '      - Sunset kiosk\n';

/// The `--mind-map-json` of the last `memex update`, decoded.
Map<String, Object?>? _lastMindMap(MindMapHarness h) {
  final json = h.cliUpdates.last.flag('mind-map-json');
  return json == null ? null : jsonDecode(json) as Map<String, Object?>;
}

/// The offset of node box [key] from the central node's box: a map
/// position that a pan does not move.
Offset _rel(MindMapHarness h, String key) =>
    h.rectOf(key).topLeft - h.rectOf('c').topLeft;

/// Shows the map at 100% about the canvas centre.
Future<void> _actualSize(MindMapHarness h) async {
  h.viewportApi.actualSize();
  await h.settle();
}

void main() {
  holdFontFetches();

  group('AC3 the drag slop', () {
    testWidgets(
      'desktop a press on 2.1 below the slop only selects and at the slop shows the ghost and the pill',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.ms.selection, isNull);
        var p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(2, 0));
        await p.moveBy(const Offset(1.9, 0));
        expect(h.ghost, findsNothing, reason: 'below the 4 px slop');
        expect(h.pill, findsNothing);
        await p.up();
        await h.settle();

        expect(h.ms.selection, [2, 1], reason: 'the click selects');
        expect(h.dragShown, isFalse);
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty, reason: '0 PATCH');
        expect(h.storedBody, _body);
        expect(h.ms.canUndo, isFalse);

        // Moved by exactly the slop, the same press starts a drag.
        p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(4, 0));
        expect(h.ghost, findsOneWidget, reason: '4 px is the slop');
        expect(h.pill, findsOneWidget);

        // Off every target the release changes nothing.
        await p.moveTo(h.belowAll(40));
        await p.up();
        await h.fireDebounce();
        expect(h.dragShown, isFalse);
        expect(h.cliUpdates, isEmpty);
      },
    );

    testWidgets(
      'desktop a press moved less than the slop and released selects with no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        final p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(0, 3.9));
        expect(h.dragShown, isFalse, reason: 'below the 4 px slop');
        await p.up();
        await h.settle();
        expect(h.ms.selection, [2, 1]);
        expect(h.dragShown, isFalse);
      },
    );

    testWidgets(
      'desktop a press on empty space and a move draws a selection box and starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        final before = h.viewport!.offset;
        final p = await h.pressAt(h.emptyPoint());
        await p.moveTo(p.at + const Offset(60, 0), steps: 6);
        expect(h.dragShown, isFalse);
        expect(find.byKey(const ValueKey<String>('mind-map-selection-box')), findsOneWidget);
        await p.up();
        await h.settle();
        expect(h.viewport!.offset, before, reason: 'empty space never pans');
        expect(h.dragShown, isFalse);
      },
    );

    testWidgets(
      'desktop a press on the central node and a move pans and starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        final before = h.viewport!.offset;
        final p = await h.pressAt(h.rectOf('c').center);
        await p.moveTo(p.at + const Offset(60, 0), steps: 6);
        expect(h.dragShown, isFalse);
        await p.up();
        await h.settle();
        expect(h.viewport!.offset.dx, greaterThan(before.dx + 30));
        expect(h.dragShown, isFalse);
      },
    );
  });

  group('AC4-AC10 drops', () {
    testWidgets(
      'desktop dragging Time Out Market onto the middle of Where to stay makes it the last child with one save and one undo step',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.ms.canUndo, isFalse);
        final target = h.rectOf('1').center;
        h.expectA3('2.1', target, wi375MoveInto);

        final p = await h.pickUp('2.1');
        await p.moveTo(target);
        h.expectPill(wi375MoveInto);
        expect(h.ghost, findsOneWidget);
        await p.up();
        await h.settle();

        expect(h.dragShown, isFalse, reason: 'the drop ends the drag');
        expect(h.childTexts(const [1]).last, 'Time Out Market');
        expect(h.childTexts(const [2]), ['Pastéis de nata']);
        expect(h.cliUpdates, isEmpty, reason: 'the save waits the debounce');
        await h.fireDebounce();
        expect(h.cliUpdates, hasLength(1), reason: 'exactly 1 PATCH');
        expect(h.cliUpdates.single.body, _timeOutIntoStay);
        expect(h.storedBody, _timeOutIntoStay);

        // One undo step: Move “Time Out Market”, and undoing it empties the
        // history again.
        expect(h.ms.canUndo, isTrue);
        expect(h.ms.undoLabel, 'Move “Time Out Market”');
        h.map.undo();
        await h.fireDebounce();
        expect(h.storedBody, _body);
        expect(h.ms.canUndo, isFalse, reason: 'the drop was one step');
      },
    );

    testWidgets(
      'desktop a dropped branch carries its continuation lines re-indented',
      (tester) async {
        final h = await pumpMindMap(tester);
        final target = h.rectOf('1.1').center;
        h.expectA3('3.0', target, 'Move into Book by Friday');

        await h.dropAt('3.0', target);
        await h.fireDebounce();

        expect(h.cliUpdates, hasLength(1));
        expect(h.cliUpdates.single.body, _tramIntoBook);
      },
    );

    testWidgets(
      'desktop releasing on a between slot reorders the branch with one save and one undo step',
      (tester) async {
        final h = await pumpMindMap(tester);
        final slot = h.gapPoint('3.0', '3.1');
        h.expectA3('3.2', slot, wi375Between);

        final p = await h.pickUp('3.2');
        await p.moveTo(slot);
        h.expectPill(wi375Between);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.childTexts(const [3]), [
          'Tram 28',
          'Miradouros',
          'Belém Tower',
        ]);
        expect(h.cliUpdates, hasLength(1));
        expect(h.cliUpdates.single.body, _miradourosUp);
        expect(h.ms.undoLabel, 'Move “Miradouros”');
        h.map.undo();
        await h.fireDebounce();
        expect(h.storedBody, _body);
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'desktop releasing between two children of another parent re-parents the branch there',
      (tester) async {
        final h = await pumpMindMap(tester);
        final slot = h.gapPoint('2.0', '2.1');
        h.expectA3('4.1', slot, 'Between Pastéis de nata and Time Out Market');

        await h.dropAt('4.1', slot);
        await h.fireDebounce();

        expect(h.childTexts(const [2]), [
          'Pastéis de nata',
          'Cascais',
          'Time Out Market',
        ]);
        expect(h.childTexts(const [4]), ['Sintra']);
        expect(h.cliUpdates, hasLength(1));
        expect(h.cliUpdates.single.body, _cascaisToEat);
        expect(h.ms.canUndo, isTrue);
      },
    );

    testWidgets(
      'desktop in Balanced dropping main branch Day trips on the other side saves its side and leaves the body',
      (tester) async {
        final h = await pumpMindMap(tester);
        final target = h.belowAll(40);
        h.expectA3('4', target, wi375ToRight);

        final p = await h.pickUp('4');
        await p.moveTo(target);
        h.expectPill(wi375ToRight);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.cliUpdates, hasLength(1), reason: '1 PATCH');
        expect(h.cliUpdates.single.body, _body, reason: 'body unchanged');
        final saved = _lastMindMap(h);
        expect(saved?['sides'], {'Day trips': 'right'});
        expect(saved?['collapsed'], [
          ['See', 'Miradouros'],
        ]);
        expect(h.storedMindMap?['sides'], {'Day trips': 'right'});
        expect(h.rectOf('4').left, greaterThan(h.rectOf('c').right));

        // Undo restores the previous sides (none).
        h.map.undo();
        await h.fireDebounce();
        expect(h.storedMindMap?['sides'], isNull);
        expect(h.storedBody, _body);
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'desktop in Balanced dropping a main branch between two main branches on the other side moves it there and writes its side',
      (tester) async {
        final h = await pumpMindMap(tester);
        final slot = h.gapPoint('0', '1');
        h.expectA3('4', slot, 'Between Getting there and Where to stay');

        await h.dropAt('4', slot);
        await h.fireDebounce();

        expect(h.mainTexts, [
          'Getting there',
          'Day trips',
          'Where to stay',
          'Eat & drink',
          'See',
        ]);
        expect(h.cliUpdates, hasLength(1));
        expect(h.cliUpdates.single.body, _dayTripsSecond);
        expect(_lastMindMap(h)?['sides'], {'Day trips': 'right'});
        expect(h.ms.canUndo, isTrue);
      },
    );

    testWidgets(
      'desktop in Right layout a main branch dragged where Balanced switches sides shows no side outcome and keeps sides',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          viewState: lisbonViewState(MindMapLayoutStyle.right),
        );
        expect(h.ms.viewState.layout, MindMapLayoutStyle.right);
        final c = h.rectOf('c');
        final across = [
          Offset(c.left - 60, c.center.dy),
          Offset(c.left - 60, c.top - 40),
          h.belowAll(-40),
        ];
        final p = await h.pickUp('4');
        for (final point in across) {
          h.expectA3('4', point, wi375Cancel);
          await p.moveTo(point);
          expect(
            h.pillWords,
            isNot(
              anyOf(wi375Squash('To left side'), wi375Squash(wi375ToRight)),
            ),
          );
          h.expectPill(wi375Cancel);
        }
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.cliUpdates, isEmpty, reason: 'nothing to save');
        expect(h.storedMindMap?['sides'], isNull);
        expect(h.storedMindMap?['layout'], 'right');
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'desktop dropping a branch onto its own descendant shows the red refusal pill and changes nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final pastries = h.rectOf('2.0');
        final border = Offset(pastries.left + 1, pastries.center.dy);
        final normalBorder = await h.probe(border);

        final p = await h.pickUp('2');
        // A valid target first: the pill's border is the neutral line.
        await p.moveTo(h.rectOf('1').center);
        h.expectPill('Move into Where to stay');
        final calm = h.tester.getRect(h.pill);
        final calmEdge = await h.probe(
          Offset(calm.center.dx, calm.top.roundToDouble()),
        );
        expect(
          wi375Channel(calmEdge, 0) - wi375Channel(calmEdge, 1),
          lessThan(8),
          reason: 'a valid outcome has the line3 border',
        );

        // Over Pastéis de nata, inside the dragged branch.
        h.expectA3('2', pastries.center, wi375Refused);
        await p.moveTo(pastries.center);
        h.expectPill(wi375Refused);
        final red = h.tester.getRect(h.pill);
        final redEdge = await h.probe(
          Offset(red.center.dx, red.top.roundToDouble()),
        );
        expect(
          wi375Channel(redEdge, 0) - wi375Channel(redEdge, 1),
          greaterThan(12),
          reason: 'the refusal pill has the dangerLine border: $redEdge',
        );
        final targetBorder = await h.probe(border);
        expect(
          wi375Channel(targetBorder, 0),
          greaterThan(180),
          reason: 'the 2 px danger border: $targetBorder',
        );
        expect(
          wi375Channel(targetBorder, 0) - wi375Channel(targetBorder, 1),
          greaterThan(80),
          reason: 'the 2 px danger border: $targetBorder',
        );
        expect(wi375Delta(targetBorder, normalBorder), greaterThan(60));

        await p.up();
        await h.settle();
        await h.fireDebounce();
        expect(h.dragShown, isFalse);
        expect(h.cliUpdates, isEmpty, reason: '0 PATCH');
        expect(h.ms.canUndo, isFalse, reason: '0 undo steps');
        expect(h.body, _body, reason: 'the body is byte-identical');
        expect(h.storedBody, _body);
      },
    );

    testWidgets(
      'desktop releasing off every target sends nothing and adds no undo step',
      (tester) async {
        final h = await pumpMindMap(tester);
        final off = h.belowAll(40);
        h.expectA3('2.1', off, wi375Cancel);

        final p = await h.pickUp('2.1');
        await p.moveTo(off);
        h.expectPill(wi375Cancel);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.dragShown, isFalse);
        expect(h.cliUpdates, isEmpty);
        expect(h.ms.canUndo, isFalse);
        expect(h.body, _body);
        expect(h.childTexts(const [2]), ['Pastéis de nata', 'Time Out Market']);
      },
    );
  });

  group('AC11 Esc', () {
    testWidgets(
      'desktop Esc during a drag removes the ghost and the pill at once and the release does nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.tapNode('2.1');
        expect(h.ms.selection, [2, 1]);
        final target = h.rectOf('1').center;

        final p = await h.pickUp('2.1');
        await p.moveTo(target);
        h.expectPill(wi375MoveInto);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(h.ghost, findsNothing, reason: 'Esc removes the ghost at once');
        expect(h.pill, findsNothing, reason: 'Esc removes the pill at once');

        // The pointer is still down: moving it brings nothing back.
        await p.moveBy(const Offset(6, 0));
        await p.moveBy(const Offset(-6, 0));
        expect(h.dragShown, isFalse);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.cliUpdates, isEmpty, reason: '0 PATCH');
        expect(h.ms.canUndo, isFalse);
        expect(h.ms.selection, [2, 1], reason: 'the release selects nothing');
        expect(h.body, _body);
      },
    );

    testWidgets('desktop Esc with no drag still reaches the map keys', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.rightClick('0.1');
      expect(h.nodeMenu, findsOneWidget);
      await h.press(LogicalKeyboardKey.escape);
      expect(h.nodeMenu, findsNothing, reason: 'Esc closes the node menu');
    });
  });

  group('AC12 auto-scroll', () {
    testWidgets(
      'desktop holding the pointer in the edge band scrolls the viewport toward that edge on the app clock without layout',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final area = h.canvasRect;
        final runs = debugMindMapLayoutRuns;

        final p = await h.pickUp('2.1');
        // 24 px inside the right edge: halfway into the 48 px band, so
        // 300 px/s (pack 375: linear 0 at the band's inner edge to 600 at
        // the edge).
        await p.moveTo(Offset(area.right - 24, area.center.dy));
        final start = h.viewport!.offset;

        // Frames alone do not scroll: the scroll is timed by the app clock.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(h.viewport!.offset, start, reason: 'no app time has passed');

        final xs = <double>[start.dx];
        for (var i = 0; i < 10; i++) {
          h.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
          xs.add(h.viewport!.offset.dx);
          expect(h.viewport!.offset.dy, closeTo(start.dy, 0.01));
        }
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i], lessThanOrEqualTo(xs[i - 1]), reason: 'monotonic');
        }
        expect(
          start.dx - xs.last,
          closeTo(150, 40),
          reason: '500 ms at 300 px/s toward the right edge',
        );

        // Leaving the band stops it.
        await p.moveTo(area.center);
        final stopped = h.viewport!.offset;
        for (var i = 0; i < 6; i++) {
          h.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(h.viewport!.offset, stopped, reason: 'out of the band');

        // The left band scrolls the other way.
        await p.moveTo(Offset(area.left + 8, area.center.dy));
        final left = h.viewport!.offset.dx;
        for (var i = 0; i < 4; i++) {
          h.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          h.viewport!.offset.dx - left,
          closeTo(100, 30),
          reason: '200 ms at 500 px/s toward the left edge',
        );

        expect(
          debugMindMapLayoutRuns,
          runs,
          reason: 'no layout on hover or scroll (TD9)',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );
  });

  group('AC13 press owners', () {
    testWidgets(
      'desktop a press on a task box or a link chip held and moved beyond the slop starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        for (final seam in [
          'mind-map-task-box-1.1',
          'mind-map-link-chip-1.0',
        ]) {
          final box = h.byKey(seam);
          expect(box, findsOneWidget, reason: seam);
          final p = await h.pressAt(tester.getRect(box).center);
          // Held past the long-press time, then moved beyond the slop.
          h.clock.advance(const Duration(milliseconds: 600));
          await tester.pump(const Duration(milliseconds: 600));
          await p.moveTo(p.at + const Offset(40, 12), steps: 6);
          expect(h.ghost, findsNothing, reason: '$seam takes its press');
          expect(h.pill, findsNothing, reason: '$seam takes its press');
          await p.up();
          await h.settle();
        }
        expect(h.ms.undoLabel ?? '', isNot(startsWith('Move')));
        expect(h.childTexts(const [1]), hasLength(2));

        // The same cards' bodies do drag: only the box and the chip own
        // their press.
        for (final key in ['1.1', '1.0']) {
          final card = h.rectOf(key);
          final p = await h.pressAt(Offset(card.right - 8, card.center.dy));
          await p.moveTo(p.at + const Offset(40, 12), steps: 6);
          expect(h.ghost, findsOneWidget, reason: 'the body of $key drags');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await p.up();
          await h.settle();
        }
      },
    );
  });

  group('AC14 reflow', () {
    testWidgets(
      'desktop after a drop the map reflows over the animation duration',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        final old = _rel(h, '2.0');
        final p = await h.pickUp('2.1');
        await p.moveTo(h.rectOf('1').center);
        await p.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final mid = _rel(h, '2.0');
        await tester.pump(const Duration(milliseconds: 100));
        final at200 = _rel(h, '2.0');
        await tester.pump(const Duration(milliseconds: 500));
        final end = _rel(h, '2.0');

        expect((end.dy - old.dy).abs(), greaterThan(10), reason: 'it moves');
        final lo = math.min(old.dy, end.dy);
        final hi = math.max(old.dy, end.dy);
        expect(mid.dy, greaterThan(lo + 1), reason: 'mid reflow');
        expect(mid.dy, lessThan(hi - 1), reason: 'mid reflow');
        expect(at200.dy, closeTo(end.dy, 0.5), reason: 'done at 200 ms');
        expect(at200.dx, closeTo(end.dx, 0.5));
      },
    );

    for (final (name, features) in [
      (
        'desktop with Reduce Motion a drop reflows on the next frame',
        const FakeAccessibilityFeatures(reduceMotion: true),
      ),
      (
        'desktop with Remove animations a drop reflows on the next frame',
        const FakeAccessibilityFeatures(disableAnimations: true),
      ),
    ]) {
      testWidgets(name, (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        final old = _rel(h, '2.0');
        final p = await h.pickUp('2.1');
        await p.moveTo(h.rectOf('1').center);
        await p.up();
        await tester.pump();
        final next = _rel(h, '2.0');
        await tester.pump(const Duration(milliseconds: 500));
        final end = _rel(h, '2.0');
        expect((end.dy - old.dy).abs(), greaterThan(10));
        expect(next.dy, closeTo(end.dy, 0.5), reason: 'final after one frame');
        expect(next.dx, closeTo(end.dx, 0.5));
      });
    }
  });

  group('AC17 desktop words', () {
    testWidgets(
      'desktop pill words for move into between side refused and cancel',
      (tester) async {
        final h = await pumpMindMap(tester);
        final p = await h.pickUp('4');
        for (final (point, words) in [
          (h.rectOf('1').center, wi375MoveInto),
          (h.gapPoint('3.0', '3.1'), wi375Between),
          (h.belowAll(40), wi375ToRight),
          (h.rectOf('4.0').center, wi375Refused),
          (h.belowAll(-40), wi375Cancel),
        ]) {
          h.expectA3('4', point, words);
          await p.moveTo(point);
          h.expectPill(words);
        }
        // The node names are bold (600); the other words are not.
        await p.moveTo(h.rectOf('1').center);
        expect(wi375WeightOf(tester, h.pill, 'Where to stay'), FontWeight.w600);
        expect(
          wi375WeightOf(tester, h.pill, 'Move into'),
          isNot(FontWeight.w600),
        );
        await p.moveTo(h.gapPoint('3.0', '3.1'));
        expect(wi375WeightOf(tester, h.pill, 'Tram 28'), FontWeight.w600);
        expect(wi375WeightOf(tester, h.pill, 'Belém Tower'), FontWeight.w600);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
        expect(h.cliUpdates, isEmpty);
      },
    );
  });

  group('AC18 dim', () {
    testWidgets(
      'desktop while dragging the dragged branch draws dimmed and the other nodes do not',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        await h.tapNode('2');
        final keys = ['2', '2.0', '2.1'];
        final before = {
          for (final k in [...keys, '1', '0']) k: await h.probe(h.fillProbe(k)),
        };
        // The undimmed node fill is the card colour (pack _common.md).
        wi375ExpectColor(before['2.0']!, OmColors.surface3, reason: '2.0');

        final p = await h.pickUp('2');
        final area = h.canvasRect;
        await p.moveTo(Offset(area.left + 120, area.top + 90));
        expect(h.ghost, findsOneWidget);
        for (final k in keys) {
          final now = await h.probe(h.fillProbe(k));
          expect(
            wi375Delta(now, before[k]!),
            greaterThan(4),
            reason: '$k dims: $now vs ${before[k]}',
          );
          wi375ExpectColor(
            now,
            wi375Blend(wi375Surface0, before[k]!, 0.35),
            reason: '$k at 0.35',
          );
        }
        for (final k in ['1', '0']) {
          final now = await h.probe(h.fillProbe(k));
          expect(
            wi375Delta(now, before[k]!),
            lessThanOrEqualTo(1),
            reason: '$k is not dragged',
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
        // Cancelled: the branch draws at full strength again.
        final back = await h.probe(h.fillProbe('2.0'));
        expect(wi375Delta(back, before['2.0']!), lessThanOrEqualTo(1));
      },
    );
  });

  group('ghost and pill', () {
    testWidgets(
      'desktop the ghost shows the node text keeps the grab offset and is 36 high',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final card = h.rectOf('2.1');
        final grab = card.topLeft + const Offset(20, 10);
        final p = await h.pickUp('2.1', at: grab);
        final to = h.canvasRect.center + const Offset(-200, -150);
        await p.moveTo(to);

        final ghost = tester.getRect(h.ghost);
        expect(ghost.height, closeTo(36, 0.5));
        expect(ghost.width, closeTo(card.width, 2), reason: 'text + 26');
        expect(ghost.left, closeTo(to.dx - 20, 4.5), reason: 'grab offset');
        expect(ghost.top, closeTo(to.dy - 10, 4.5), reason: 'grab offset');
        expect(h.textUnder(h.ghost), wi375Squash('Time Out Market'));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );

    testWidgets('desktop the ghost of a branch shows its descendant count', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      final p = await h.pickUp('2');
      await p.moveTo(h.belowAll(-40));
      expect(h.textUnder(h.ghost), wi375Squash('Eat & drink+4'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await p.up();
      await h.settle();
    });

    testWidgets(
      'desktop the pill sits centred 14 above the target outline and flips below near the top',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        var target = h.rectOf('1');
        var p = await h.pickUp('2.1');
        await p.moveTo(target.center);
        var pill = tester.getRect(h.pill);
        expect(pill.height, closeTo(30, 0.5));
        expect(pill.center.dx, closeTo(target.center.dx, 1.5));
        expect(
          pill.bottom,
          closeTo(target.top - 5 - 14, 2.5),
          reason: '14 above the outline 5 px outside the card',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();

        // Near the map area's top there is no room above: it flips below.
        await h.panSoThat(
          target.topLeft,
          Offset(target.left, h.canvasRect.top + 40),
        );
        target = h.rectOf('1');
        p = await h.pickUp('2.1');
        await p.moveTo(target.center);
        pill = tester.getRect(h.pill);
        expect(
          pill.top,
          closeTo(target.bottom + 5 + 6, 2.5),
          reason: '6 below the outline',
        );
        expect(pill.center.dx, closeTo(target.center.dx, 1.5));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );
  });

  group('AC19 drag then undo (interim for #361 journey)', () {
    testWidgets(
      'desktop drag journey dragging Where to stay to the other side then cmd Z restores the body and mind map',
      (tester) async {
        const twoBranches = '- Getting there\n- Where to stay\n';
        final h = await pumpMindMap(tester, body: twoBranches);
        expect(h.rectOf('1').right, lessThan(h.rectOf('c').left));
        // The stored value as it is, not defaulted: none before the drag.
        // A4's undo restores its snapshot, an empty `mind_map: {}`: the same
        // value (no settings), so the check is that nothing of the drag is
        // left in it (review r1 F8).
        final before = h.storedMindMap;
        expect(before, isNull, reason: 'precondition: no mind_map stored');
        final target = h.belowAll(40);
        h.expectA3('1', target, wi375ToRight);

        await h.dropAt('1', target);
        await h.fireDebounce();
        expect(h.cliUpdates, hasLength(1));
        expect(h.storedMindMap?['sides'], {'Where to stay': 'right'});
        expect(h.storedBody, twoBranches);

        await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
        await h.fireDebounce();
        expect(h.storedBody, twoBranches);
        // Either shape A4's snapshot can leave (absent or an empty map),
        // and in both no side of the drag is left behind.
        expect(
          h.storedMindMap,
          anyOf(isNull, isEmpty),
          reason: 'the mind_map is as it was: absent or empty, nothing else',
        );
        expect(h.storedMindMap?['sides'], isNull);
      },
    );
  });

  group('viewport seam', () {
    testWidgets('desktop the drag layer reads the map viewport provider', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      // D17: the pan the drag starts from is the one the provider holds.
      h.viewportApi.set(
        MindMapViewport(
          offset: h.viewport!.offset + const Offset(-40, 0),
          zoom: h.viewport!.zoom,
        ),
      );
      await h.settle();
      final target = h.rectOf('1').center;
      h.expectA3('2.1', target, wi375MoveInto);
      final p = await h.pickUp('2.1');
      await p.moveTo(target);
      h.expectPill(wi375MoveInto);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await p.up();
      await h.settle();
    });
  });
}
