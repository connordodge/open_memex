// WI #375 (C5, Spec #349 R65, R70-R73, TD9; rulings D2a, D3, D14, D16;
// pack design/348-mind-maps/packs/375.md; review r1 F1-F5): the contracts of
// the desktop drag layer that the other drag files leave to the goldens or to
// the happy path.
//
// - A body that changes under a press or a drag (another device, an agent,
//   a map shortcut) cancels it: the dragged index path may name another node
//   now (F1/F3). A fold, a selection or a pan does not.
// - The layer measures with the host's measurer, so a counting measurer sees
//   every call and a drag runs no layout (F2, TD9).
// - The target marks (the slot bar, the move-into ring, the side zone) are
//   too small for the goldens' 0.5% bound: each is probed as pixels (F4).
// - The pill's words are A3's label at an edge slot too (F5).
//
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_drag_pixels.dart';
import '../../support/mind_map_drag_rig.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

final _body = lisbonBody(ginjinha: false);

/// What another device stores: a new first main branch above [_body].
final _external = '- New first\n$_body';

/// A measurer that counts every [measure] call.
class _Counting extends MindMapMeasurer {
  _Counting(super.measureText);

  int calls = 0;

  @override
  Size measure(String text, MindMapRole role) {
    calls++;
    return super.measure(text, role);
  }
}

/// The desktop map measured by a [_Counting] measurer per text scale.
Override _countingMeasurer(List<_Counting> into) =>
    mindMapMeasurerOverrideProvider.overrideWithValue((scaler) {
      final real = mindMapTextMeasurer(
        MindMapMetrics.desktop,
        textScaler: scaler,
      );
      final m = _Counting(real.measureText);
      into.add(m);
      return m;
    });

int _calls(List<_Counting> measurers) =>
    measurers.fold(0, (n, m) => n + m.calls);

/// Shows the map at 100% about the canvas centre.
Future<void> _actualSize(MindMapHarness h) async {
  h.viewportApi.actualSize();
  await h.settle();
}

/// The ghost and the pill, a little grown: the marks under them are hidden.
List<Rect> _overlays(MindMapHarness h) => [
  for (final f in [h.ghost, h.pill])
    if (f.evaluate().isNotEmpty) h.tester.getRect(f).inflate(3),
];

void main() {
  holdFontFetches();

  group('review r1 F1 F3: a body that changes under the drag cancels it', () {
    testWidgets(
      'desktop a change of the map body from elsewhere mid drag cancels the drag and the release commits nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        final target = h.rectOf('1').center;
        final p = await h.pickUp('2.1');
        await p.moveTo(target);
        h.expectPill(wi375MoveInto);

        await h.externalChange(body: _external);
        expect(h.ghost, findsNothing, reason: 'the ghost goes at once');
        expect(h.pill, findsNothing, reason: 'the pill goes at once');

        // The pointer is still down over where the target was.
        await p.moveBy(const Offset(6, 0));
        await p.moveBy(const Offset(-6, 0));
        expect(h.dragShown, isFalse, reason: 'nothing comes back');
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.cliUpdates, isEmpty, reason: '0 PATCH from the release');
        expect(h.ms.canUndo, isFalse, reason: 'no undo step');
        expect(h.storedBody, _external, reason: 'the other write stands');
        expect(h.body, _external);
      },
    );

    testWidgets(
      'desktop a map shortcut mid drag cancels the drag and moves nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        // Tram 28 is selected: Delete removes it, so Belém Tower (3.1) is
        // 3.0 afterwards and 3.1 names Miradouros.
        await h.tapNode('3.0');
        expect(h.ms.selection, [3, 0]);
        final stay = h.childTexts(const [1]);
        final target = h.rectOf('1').center;
        final p = await h.pickUp('3.1');
        await p.moveTo(target);
        h.expectPill(wi375MoveInto);

        await h.press(LogicalKeyboardKey.delete);
        expect(h.childTexts(const [3]), ['Belém Tower', 'Miradouros']);
        expect(h.dragShown, isFalse, reason: 'the shortcut cancelled the drag');

        await p.moveTo(h.rectOf('1').center);
        expect(h.dragShown, isFalse);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(
          h.childTexts(const [1]),
          stay,
          reason: 'Miradouros did not move into Where to stay',
        );
        expect(h.childTexts(const [3]), ['Belém Tower', 'Miradouros']);
        expect(h.cliUpdates, hasLength(1), reason: 'only the Delete saved');
        expect(h.ms.undoLabel, isNot(startsWith('Move')));
      },
    );

    testWidgets(
      'desktop a fold a selection and a pan mid drag keep the drag and the release moves the branch',
      (tester) async {
        final h = await pumpMindMap(tester);
        final p = await h.pickUp('2.1');
        await p.moveTo(h.rectOf('1').center);
        h.expectPill(wi375MoveInto);

        h.map.select([0]);
        h.map.run(const ToggleFold([4]));
        h.viewportApi.set(
          MindMapViewport(
            offset: h.viewport!.offset + const Offset(-20, 0),
            zoom: h.viewport!.zoom,
          ),
        );
        await h.settle();
        expect(h.ghost, findsOneWidget, reason: 'the ghost stays');
        expect(h.pill, findsOneWidget, reason: 'the pill stays');

        final target = h.rectOf('1').center;
        h.expectA3('2.1', target, wi375MoveInto);
        await p.moveTo(target);
        h.expectPill(wi375MoveInto);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.childTexts(const [1]).last, 'Time Out Market');
        expect(h.ms.undoLabel, 'Move “Time Out Market”');
      },
    );

    testWidgets(
      'desktop a change of the map body between the press and the pickup abandons the press',
      (tester) async {
        final h = await pumpMindMap(tester);
        final stay = h.childTexts(const [1]);
        final p = await h.pressAt(h.rectOf('2.1').center);
        // Swap Eat & drink's two children: 2.1 names Pastéis de nata now.
        h.map.run(const MoveUp([2, 1]));
        await tester.pump();
        expect(h.childTexts(const [2]), ['Time Out Market', 'Pastéis de nata']);

        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isFalse, reason: 'the old press starts no drag');
        await p.moveTo(h.rectOf('1').center);
        expect(h.dragShown, isFalse);
        await p.up();
        await h.settle();
        await h.fireDebounce();

        expect(h.childTexts(const [1]), stay, reason: 'nothing moved');
        expect(h.childTexts(const [2]), ['Time Out Market', 'Pastéis de nata']);
        expect(h.cliUpdates, hasLength(1), reason: 'only the swap saved');
      },
    );
  });

  group('review r1 F2 TD9: the layer measures with the host measurer', () {
    testWidgets(
      'desktop a press on a card with a link measures with the host measurer and a drag then runs no measure and no layout',
      (tester) async {
        final measurers = <_Counting>[];
        final h = await pumpMindMap(
          tester,
          overrides: [_countingMeasurer(measurers)],
        );
        await _actualSize(h);
        expect(_calls(measurers), greaterThan(0), reason: 'the view measured');
        final area = h.canvasRect;

        // 1.0 holds a link chip: the press looks for it with the measurer.
        final before = _calls(measurers);
        final p = await h.pressAt(h.fillProbe('1.0'));
        expect(
          _calls(measurers),
          greaterThan(before),
          reason: 'the chip lookup used the host measurer',
        );
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.ghost, findsOneWidget, reason: 'the drag runs');

        final calls = _calls(measurers);
        final runs = debugMindMapLayoutRuns;
        for (final to in [
          h.rectOf('1').center,
          h.gapPoint('3.0', '3.1'),
          h.belowAll(40),
          Offset(area.right - 20, area.center.dy),
        ]) {
          await p.moveTo(to);
        }
        for (var i = 0; i < 4; i++) {
          h.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(_calls(measurers), calls, reason: 'no measure on hover/scroll');
        expect(debugMindMapLayoutRuns, runs, reason: 'no layout');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );
  });

  group('review r1 F5: the pill reads the outcome label at an edge slot', () {
    testWidgets(
      'desktop the pill words at the first and the last slot of a parent are the Above and Below labels',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        const dragged = '0.1';
        final layout = h.shownLayout();
        final state = h.ms.viewState.forDocument(h.ms.doc);
        final area = h.canvasRect.deflate(30);
        final byWords = <String, Offset>{};
        for (var y = area.top; y < area.bottom; y += 6) {
          for (var x = area.left; x < area.right; x += 6) {
            final point = Offset(x, y);
            final outcome = dropOutcomeAt(
              layout,
              h.toMap(point),
              wi375Path(dragged),
              state,
            );
            final label = outcome.label;
            if (label.startsWith('Above ') || label.startsWith('Below ')) {
              byWords.putIfAbsent(label, () => point);
            }
          }
        }
        final above = byWords.keys.where((l) => l.startsWith('Above '));
        final below = byWords.keys.where((l) => l.startsWith('Below '));
        expect(above, isNotEmpty, reason: 'a first slot exists on the map');
        expect(below, isNotEmpty, reason: 'a last slot exists on the map');

        final p = await h.pickUp(dragged);
        for (final label in byWords.keys) {
          await p.moveTo(byWords[label]!);
          h.expectA3(dragged, byWords[label]!, label);
          h.expectPill(label);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
        expect(h.cliUpdates, isEmpty);
      },
    );
  });

  group('review r1 F4: the target marks are drawn', () {
    testWidgets(
      'desktop a between slot draws the accent bar at its slot and nowhere else',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final slot = h.gapPoint('2.0', '2.1');
        final outcome = h.a3At('4.1', slot);
        expect(outcome, isA<DropBetween>());
        final slotRect = (outcome as DropBetween).slotRect;
        final shown = h.viewport!.toView(slotRect).shift(h.canvasRect.topLeft);
        final fromRight = h.rectOf('2.0').center.dx < h.rectOf('c').center.dx;
        final length = shown.width + 24;
        final x0 = fromRight ? shown.right - length : shown.left;
        final x1 = fromRight ? shown.right : shown.left + length;
        final y = shown.center.dy;

        final p = await h.pickUp('4.1');
        await p.moveTo(slot);
        h.expectPill(outcome.label);
        final overlays = _overlays(h);

        // The bar: 2 px thick through the slot's middle, inside its ends.
        final on = await wi375Ink(h.tester, [
          wi375Strip(x0 + 12, x1 - 12, y),
        ], overlays);
        expect(on.$1, greaterThan(15), reason: 'enough of the bar is in view');
        expect(on.$2 / on.$1, greaterThan(0.9), reason: 'the bar is accent');

        // Not one slot up or down, and not above or below the bar.
        for (final dy in [-7.0, 7.0, -16.0, 16.0]) {
          final off = await wi375Ink(h.tester, [
            wi375Strip(x0 + 12, x1 - 12, y + dy, rows: 1),
          ], overlays);
          expect(
            off.$2,
            lessThanOrEqualTo(off.$1 ~/ 10),
            reason: 'no bar ${dy}px off the slot',
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );

    testWidgets(
      'desktop a move into draws the dashed accent ring 5 px outside the target and not further out',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final target = h.rectOf('1');
        final p = await h.pickUp('2.1');
        await p.moveTo(target.center);
        h.expectPill(wi375MoveInto);
        final overlays = _overlays(h);

        // The straight part of the outline's top edge, 5.5 px out (the
        // ghost's shadow darkens its bottom edge).
        Rect row(double out) => wi375Strip(
          target.left + 22,
          target.right - 22,
          target.top - 5.5 + out,
          rows: 2,
        );
        final ring = [row(0)];
        final on = await wi375Ink(h.tester, ring, overlays);
        expect(on.$1, greaterThan(10), reason: 'enough of the ring is in view');
        expect(
          on.$2 / on.$1,
          allOf(greaterThan(0.25), lessThan(0.9)),
          reason: 'dashed: ${on.$2} of ${on.$1} columns',
        );

        final far = [row(-12)];
        final off = await wi375Ink(h.tester, far, overlays);
        expect(
          off.$2,
          lessThanOrEqualTo(off.$1 ~/ 10),
          reason: 'no ring 12 px further out',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );

    testWidgets(
      'desktop a side switch draws the dashed accent drop zone after the last main branch of that side',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _actualSize(h);
        final central = h.rectOf('c');
        final target = h.belowAll(40);
        h.expectA3('4', target, wi375ToRight);
        // The right column's main branches: the zone lands after them.
        final right = [
          for (final k in h.nodeKeys)
            if (!k.contains('.') &&
                k != 'c' &&
                h.rectOf(k).left > central.right)
              h.rectOf(k),
        ];
        expect(right, isNotEmpty, reason: 'the right side has branches');
        var bottom = right.first.bottom;
        var left = right.first.left;
        for (final r in right) {
          bottom = r.bottom > bottom ? r.bottom : bottom;
          left = r.left < left ? r.left : left;
        }
        final top = bottom + MindMapMetrics.desktop.mainBranchGap;

        final p = await h.pickUp('4');
        await p.moveTo(target);
        h.expectPill(wi375ToRight);
        final overlays = _overlays(h);

        final edges = [
          wi375Strip(left + 14, left + 120 - 14, top + 0.5, rows: 2),
          wi375Strip(left + 14, left + 120 - 14, top + 34 - 0.5, rows: 2),
        ];
        final on = await wi375Ink(h.tester, edges, overlays);
        expect(on.$1, greaterThan(10), reason: 'enough of the zone is in view');
        expect(
          on.$2 / on.$1,
          allOf(greaterThan(0.3), lessThan(0.9)),
          reason: 'a dashed edge: ${on.$2} of ${on.$1} columns',
        );

        // The zone is 120 x 34 and no taller: nothing 12 px past its edges.
        final off = await wi375Ink(h.tester, [
          wi375Strip(left + 14, left + 120 - 14, top - 12, rows: 2),
          wi375Strip(left + 14, left + 120 - 14, top + 34 + 12, rows: 2),
        ], overlays);
        expect(off.$2, lessThanOrEqualTo(off.$1 ~/ 10));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );
  });
}
