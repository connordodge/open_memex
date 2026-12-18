// WI #357 (Spec #349 R36, R71; pack 357 "Drop geometry"): dropOutcomeAt and
// its words. Bands: top 30% between (above), middle 40% into, bottom 30%
// between (below); the gap between sibling cards is between too. First slot
// `Above A`, last slot `Below B`; refused label with U+2019.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

late MindMapDocument _doc;
late MindMapLayout _balanced;
late MindMapLayout _right;
late MindMapViewState _balancedState;
late MindMapViewState _rightState;

Rect _rect(String text) => cardOf(_balanced, _doc, text).rect;

List<int> _path(String text) => nodeByText(_doc, text).indexPath;

DropOutcome _at(Offset point, String dragged, {bool right = false}) =>
    dropOutcomeAt(
      right ? _right : _balanced,
      point,
      _path(dragged),
      right ? _rightState : _balancedState,
    );

/// The point at fraction [f] of [text]'s card height, at its centre x.
Offset _band(String text, double f) {
  final r = _rect(text);
  return Offset(r.center.dx, r.top + r.height * f);
}

void main() {
  setUp(() {
    _doc = lisbonDoc(ginjinha: false);
    _balancedState = lisbonViewState(MindMapLayoutStyle.balanced)
        .forDocument(_doc);
    _rightState = lisbonViewState(MindMapLayoutStyle.right).forDocument(_doc);
    _balanced = layoutMindMap(
      _doc,
      _balancedState,
      MindMapMetrics.desktop,
      MindMapMeasurer(FakeMeasure().call),
    );
    _right = layoutMindMap(
      _doc,
      _rightState,
      MindMapMetrics.desktop,
      MindMapMeasurer(FakeMeasure().call),
    );
  });

  test('the centre of a card gives DropInto labelled Move into X', () {
    final outcome = _at(_rect('Time Out Market').center, 'Cascais');
    expect(outcome, isA<DropInto>());
    expect((outcome as DropInto).target.text, 'Time Out Market');
    expect(outcome.label, 'Move into Time Out Market');
  });

  test('the top band of a card gives DropBetween with its neighbours labelled Between A and B', () {
    final outcome = _at(_band('Time Out Market', 0.15), 'Cascais');
    expect(outcome, isA<DropBetween>());
    final between = outcome as DropBetween;
    expect(between.parent.text, 'Eat & drink');
    expect(between.index, 1);
    expect(between.above?.text, 'Pastéis de nata');
    expect(between.below?.text, 'Time Out Market');
    expect(between.label, 'Between Pastéis de nata and Time Out Market');
    // The slot bar sits between the two cards, over the column.
    final slot = between.slotRect;
    final above = _rect('Pastéis de nata');
    final below = _rect('Time Out Market');
    expect(slot.width, greaterThan(0));
    expect(slot.center.dy, greaterThanOrEqualTo(above.bottom));
    expect(slot.center.dy, lessThanOrEqualTo(below.top));
    expect(slot.left, lessThan(below.right));
    expect(slot.right, greaterThan(below.left));
  });

  test('the gap between sibling cards gives DropBetween', () {
    final below = _rect('Time Out Market');
    final outcome = _at(Offset(below.center.dx, below.top - 4), 'Cascais');
    expect(outcome, isA<DropBetween>());
    expect((outcome as DropBetween).index, 1);
    expect(outcome.label, 'Between Pastéis de nata and Time Out Market');
  });

  test('the first and last slots read Above A and Below B', () {
    final first = _at(_band('Pastéis de nata', 0.1), 'Cascais');
    expect(first, isA<DropBetween>());
    expect((first as DropBetween).index, 0);
    expect(first.above, isNull);
    expect(first.below?.text, 'Pastéis de nata');
    expect(first.label, 'Above Pastéis de nata');

    final last = _at(_band('Time Out Market', 0.9), 'Cascais');
    expect(last, isA<DropBetween>());
    expect((last as DropBetween).index, 2);
    expect(last.above?.text, 'Time Out Market');
    expect(last.below, isNull);
    expect(last.parent.text, 'Eat & drink');
    expect(last.label, 'Below Time Out Market');
  });

  test(
    'an only child gives Above and Below slots in its top and bottom bands',
    () {
      expect(nodeByText(_doc, 'Sintra').children, hasLength(1));
      final top = _at(_band('Pena Palace', 0.1), 'Cascais');
      expect(top, isA<DropBetween>());
      expect((top as DropBetween).parent.text, 'Sintra');
      expect(top.index, 0);
      expect(top.above, isNull);
      expect(top.below?.text, 'Pena Palace');
      expect(top.label, 'Above Pena Palace');

      final bottom = _at(_band('Pena Palace', 0.9), 'Cascais');
      expect(bottom, isA<DropBetween>());
      expect((bottom as DropBetween).parent.text, 'Sintra');
      expect(bottom.index, 1);
      expect(bottom.above?.text, 'Pena Palace');
      expect(bottom.below, isNull);
      expect(bottom.label, 'Below Pena Palace');

      // Its middle still moves into it.
      final middle = _at(_band('Pena Palace', 0.5), 'Cascais');
      expect(middle, isA<DropInto>());
      expect(middle.label, 'Move into Pena Palace');
    },
  );

  test('a gap slot between the dragged branch children is refused and a gap outside the column cancels', () {
    final below = _rect('Time Out Market');
    final gap = Offset(below.center.dx, below.top - 4);
    // Dragging Eat & drink over the slot between its own children.
    final refused = _at(gap, 'Eat & drink');
    expect(refused, isA<DropRefused>());
    expect((refused as DropRefused).target.text, 'Eat & drink');
    expect(refused.label, 'Can\u2019t drop into its own branch');
    // Dragging a sibling of theirs there is a slot.
    expect(_at(gap, 'Cascais'), isA<DropBetween>());
    // Left or right of the column, the gap is empty space.
    expect(_at(Offset(below.left - 3, gap.dy), 'Cascais'), isA<DropCancel>());
    expect(_at(Offset(below.right + 3, gap.dy), 'Cascais'), isA<DropCancel>());
  });

  test('a gap between the lower children of a narrow branch gives their slot, not the wide sibling slot', () {
    // Right layout: Root -> [Narrow (a1..a4), a very wide sibling]. The wide
    // card makes the main-branch stack's x range cover Narrow's children
    // column, and a gap below Narrow's own card lies inside that range too.
    final doc = MindMapDocument.parse(
      'Root',
      '- Narrow\n'
          '  - a1\n'
          '  - a2\n'
          '  - a3\n'
          '  - a4\n'
          '- Wide sibling with a very long line of text that reaches far to the right\n'
          '  - z1\n',
    );
    final state = const MindMapViewState(layout: MindMapLayoutStyle.right)
        .forDocument(doc);
    final layout = layoutMindMap(
      doc,
      state,
      MindMapMetrics.desktop,
      MindMapMeasurer(FakeMeasure().call),
    );
    final narrow = cardOf(layout, doc, 'Narrow').rect;
    final wide = layout.nodes['1']!.rect;
    final a3 = cardOf(layout, doc, 'a3').rect;
    final a4 = cardOf(layout, doc, 'a4').rect;
    // The scenario holds: the gap is below Narrow's card, left of the wide
    // card's right edge, and within the union of both main cards' x range.
    expect(a3.bottom, greaterThan(narrow.bottom));
    expect(a3.center.dx, lessThan(wide.right));
    expect(a3.center.dx, greaterThan(narrow.right));
    final point = Offset(a3.center.dx, (a3.bottom + a4.top) / 2);
    final outcome = dropOutcomeAt(layout, point, [1, 0], state);
    expect(outcome, isA<DropBetween>());
    final between = outcome as DropBetween;
    expect(between.parent.text, 'Narrow');
    expect(between.index, 3);
    expect(between.above?.text, 'a3');
    expect(between.below?.text, 'a4');
    expect(between.label, 'Between a3 and a4');
    // The slot bar sits in that gap, not between the main branches.
    expect(between.slotRect.center.dy, closeTo(point.dy, 1.01));
  });

  test('the central card gives DropInto labelled Move into the title', () {
    final over = _at(_rect(lisbonTitle).center, 'Cascais');
    expect(over, isA<DropInto>());
    expect(over.label, 'Move into $lisbonTitle');
  });

  test('a slot between main branches in Balanced carries its side and other slots carry none', () {
    final main = _rect('Where to stay');
    final mainGap = Offset(main.center.dx, main.top - 4);
    final onMain = _at(mainGap, 'Cascais');
    expect(onMain, isA<DropBetween>());
    expect((onMain as DropBetween).parent.text, lisbonTitle);
    expect(onMain.side, MindMapSide.right);
    final leftMain = _rect('Day trips');
    final onLeft = _at(Offset(leftMain.center.dx, leftMain.top + 1), 'Cascais');
    expect((onLeft as DropBetween).side, MindMapSide.left);
    final child = _rect('Time Out Market');
    final onChild = _at(Offset(child.center.dx, child.top + 1), 'Cascais');
    expect((onChild as DropBetween).side, isNull);
    // Right layout: a main-branch slot names no side.
    final rightMain = cardOf(_right, _doc, 'Where to stay').rect;
    final inRight = _at(
      Offset(rightMain.center.dx, rightMain.top + 1),
      'Cascais',
      right: true,
    );
    expect(inRight, isA<DropBetween>());
    expect((inRight as DropBetween).parent.text, lisbonTitle);
    expect(inRight.side, isNull);
  });

  test('the bands split a card 30 40 30', () {
    for (final (f, into) in [
      (0.29, false),
      (0.31, true),
      (0.5, true),
      (0.69, true),
      (0.71, false),
    ]) {
      final outcome = _at(_band('Time Out Market', f), 'Cascais');
      expect(
        outcome,
        into ? isA<DropInto>() : isA<DropBetween>(),
        reason: '$f',
      );
    }
    // Bottom band of Pastéis: the slot below it, before Time Out Market.
    final below = _at(_band('Pastéis de nata', 0.8), 'Cascais');
    expect(below, isA<DropBetween>());
    expect((below as DropBetween).index, 1);
  });

  test('a point over the dragged branch gives DropRefused labelled Cant drop into its own branch', () {
    for (final target in ['Manteigaria', 'Pastéis de nata', 'Eat & drink']) {
      final outcome = _at(_rect(target).center, 'Eat & drink');
      expect(outcome, isA<DropRefused>(), reason: target);
      expect((outcome as DropRefused).target.text, target);
      expect(outcome.label, 'Can’t drop into its own branch');
    }
    // A band of a card in the branch is refused too, not a slot.
    expect(
      _at(_band('Belém bakery', 0.1), 'Pastéis de nata'),
      isA<DropRefused>(),
    );
    // A card outside the dragged branch is not refused.
    expect(
      _at(_rect('Time Out Market').center, 'Pastéis de nata'),
      isA<DropInto>(),
    );
  });

  test('empty space gives DropCancel labelled Release to cancel', () {
    final far = _balanced.bounds.bottomRight + const Offset(200, 200);
    final outcome = _at(far, 'Cascais');
    expect(outcome, isA<DropCancel>());
    expect(outcome.label, 'Release to cancel');
    expect(const DropCancel().label, 'Release to cancel');
  });

  group('sides (R36)', () {
    test(
      'a main branch dragged across the centre in Balanced gives DropToSide',
      () {
        final central = _rect(lisbonTitle);
        final leftGap = Offset(central.left - 20, central.center.dy);
        final rightGap = Offset(central.right + 20, central.center.dy);
        expect(
          cardOf(_balanced, _doc, 'Getting there').side,
          MindMapSide.right,
        );
        expect(cardOf(_balanced, _doc, 'Day trips').side, MindMapSide.left);

        final toLeft = _at(leftGap, 'Getting there');
        expect(toLeft, isA<DropToSide>());
        expect((toLeft as DropToSide).side, MindMapSide.left);
        expect(toLeft.label, 'To left side');

        final toRight = _at(rightGap, 'Day trips');
        expect(toRight, isA<DropToSide>());
        expect((toRight as DropToSide).side, MindMapSide.right);
        expect(toRight.label, 'To right side');

        // Its own side is no side change; a deeper node never switches side.
        expect(_at(leftGap, 'Day trips'), isNot(isA<DropToSide>()));
        expect(_at(rightGap, 'Getting there'), isNot(isA<DropToSide>()));
        expect(_at(rightGap, 'Cascais'), isNot(isA<DropToSide>()));
        expect(_at(leftGap, 'Metro from airport'), isNot(isA<DropToSide>()));
      },
    );

    test(
      'a main branch released exactly on the centre line in Balanced cancels',
      () {
        final central = _rect(lisbonTitle);
        // Empty canvas straight above the map, on the centre line itself.
        final onLine = Offset(central.center.dx, _balanced.bounds.top - 100);
        final right = _at(onLine, 'Getting there');
        expect(right, isA<DropCancel>());
        expect(right.label, 'Release to cancel');
        final left = _at(onLine, 'Day trips');
        expect(left, isA<DropCancel>());
        expect(left.label, 'Release to cancel');

        // One pixel across the line switches side, either way.
        final pastLeft = Offset(onLine.dx - 1, onLine.dy);
        final pastRight = Offset(onLine.dx + 1, onLine.dy);
        expect(_at(pastLeft, 'Getting there'), isA<DropToSide>());
        expect(_at(pastRight, 'Day trips'), isA<DropToSide>());
        expect(_at(pastRight, 'Getting there'), isA<DropCancel>());
        expect(_at(pastLeft, 'Day trips'), isA<DropCancel>());
      },
    );

    test('Right layout never gives DropToSide', () {
      final central = cardOf(_right, _doc, lisbonTitle).rect;
      expect(_right.nodes, isNotEmpty);
      for (final dx in [-20.0, -120.0, -400.0]) {
        final point = Offset(central.left + dx, central.center.dy);
        for (final dragged in ['Getting there', 'Day trips', 'See']) {
          final outcome = _at(point, dragged, right: true);
          expect(outcome, isNot(isA<DropToSide>()), reason: '$dragged $dx');
        }
      }
      // Control: the same drag in Balanced does switch.
      final central2 = _rect(lisbonTitle);
      expect(
        _at(Offset(central2.left - 20, central2.center.dy), 'Getting there'),
        isA<DropToSide>(),
      );
    });
  });
}
