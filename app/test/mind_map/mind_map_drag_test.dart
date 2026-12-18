// WI #375 (Spec #349 R35, R36, R65, R70-R73, L31; rulings D2, D2a, D3, D16):
// the pure drag session both drag layers share. It asks #357's
// `dropOutcomeAt` for the outcome at a map point, gives the pill words for
// it (the same on desktop and phone, R71) and the #356 command a release
// runs (none for a refusal or a cancel).
//
// The map is boards D1/D2's "Trip to Lisbon" (Balanced: Getting there,
// Where to stay, Eat & drink on the right; See, Day trips on the left),
// laid out with the fixtures' fake measurer. Invented note text only.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drag.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

const _refused = 'Can’t drop into its own branch';

late MindMapDocument _doc;
late MindMapViewState _balancedState;
late MindMapViewState _rightState;
late MindMapLayout _balanced;
late MindMapLayout _right;

List<int> _path(String text) => nodeByText(_doc, text).indexPath;

Rect _rect(String text, {bool right = false}) =>
    cardOf(right ? _right : _balanced, _doc, text).rect;

/// The middle of the gap between the cards of [above] and [below], at the
/// centre x of [below].
Offset _gap(String above, String below, {bool right = false}) {
  final a = _rect(above, right: right);
  final b = _rect(below, right: right);
  return Offset(b.center.dx, (a.bottom + b.top) / 2);
}

/// Empty space below every card, [dx] right of the central card's centre.
Offset _below(double dx, {bool right = false}) {
  final layout = right ? _right : _balanced;
  final c = layout.nodes['c']!.rect;
  return Offset(c.center.dx + dx, layout.bounds.bottom + 60);
}

/// A session dragging [text]; fails if it cannot start.
MindMapDragSession _start(String text) {
  final session = MindMapDragSession.start(_path(text));
  expect(session, isNotNull, reason: '"$text" can start a drag');
  return session!;
}

/// A session dragging [text] that has hovered [point].
MindMapDragSession _hovered(String text, Offset point, {bool right = false}) {
  final session = MindMapDragSession.start(_path(text));
  expect(session, isNotNull, reason: '"$text" can start a drag');
  session!.hover(
    right ? _right : _balanced,
    point,
    right ? _rightState : _balancedState,
  );
  return session;
}

/// Applies [command] to the Lisbon map under Balanced.
MindMapEdit _apply(MindMapCommand command) =>
    applyMindMapCommand(_doc, _balancedState, command);

void main() {
  setUp(() {
    _doc = lisbonDoc(ginjinha: false);
    _balancedState = lisbonViewState(MindMapLayoutStyle.balanced)
        .forDocument(_doc);
    _rightState = lisbonViewState(MindMapLayoutStyle.right).forDocument(_doc);
    _balanced = layoutWith(_doc, viewState: _balancedState);
    _right = layoutWith(_doc, viewState: _rightState);
    // The fixtures' Balanced split (pack 357): the right side holds the
    // first three main branches, the left side See and Day trips.
    expect(cardOf(_balanced, _doc, 'Where to stay').side, MindMapSide.right);
    expect(cardOf(_balanced, _doc, 'Day trips').side, MindMapSide.left);
  });

  group('AC1 outcomes and pill words', () {
    test('pure session over the middle of Where to stay reads Move into Where to stay', () {
      final s = _hovered('Time Out Market', _rect('Where to stay').center);
      expect(s.outcome, isA<DropInto>());
      expect((s.outcome as DropInto).target.text, 'Where to stay');
      expect(s.pillText, 'Move into Where to stay');
    });

    test('pure session between Tram 28 and Belem Tower reads Between Tram 28 and Belem Tower', () {
      final s = _hovered('Time Out Market', _gap('Tram 28', 'Belém Tower'));
      expect(s.outcome, isA<DropBetween>());
      final between = s.outcome as DropBetween;
      expect(between.parent.text, 'See');
      expect(between.index, 1);
      expect(s.pillText, 'Between Tram 28 and Belém Tower');
    });

    test('pure session a main branch across the centre in Balanced reads To right side or To left side', () {
      final toRight = _hovered('Day trips', _below(40));
      expect(toRight.outcome, isA<DropToSide>());
      expect((toRight.outcome as DropToSide).side, MindMapSide.right);
      expect(toRight.pillText, 'To right side');

      final toLeft = _hovered('Getting there', _below(-40));
      expect(toLeft.outcome, isA<DropToSide>());
      expect((toLeft.outcome as DropToSide).side, MindMapSide.left);
      expect(toLeft.pillText, 'To left side');
    });

    test(
      'pure session over the dragged node or a descendant reads the refusal',
      () {
        final own = _hovered('Eat & drink', _rect('Eat & drink').center);
        expect(own.outcome, isA<DropRefused>());
        expect(own.pillText, _refused);

        final descendant = _hovered('Eat & drink', _rect('Manteigaria').center);
        expect(descendant.outcome, isA<DropRefused>());
        expect((descendant.outcome as DropRefused).target.text, 'Manteigaria');
        expect(descendant.pillText, _refused);
      },
    );

    test('pure session off every target reads Release to cancel', () {
      final s = _hovered('Time Out Market', _below(40));
      expect(s.outcome, isA<DropCancel>());
      expect(s.pillText, 'Release to cancel');

      // A main branch on its own side, off every card, cancels too.
      final own = _hovered('Getting there', _below(40));
      expect(own.outcome, isA<DropCancel>());
      expect(own.pillText, 'Release to cancel');
    });

    test(
      'pure session pill words are the outcome label wherever it hovers',
      () {
        // R71: the words are A3's label for the outcome at every point, the
        // same text both platforms show.
        final bounds = _balanced.bounds.inflate(40);
        final kinds = <Type>{};
        for (final dragged in ['Time Out Market', 'Day trips', 'Eat & drink']) {
          final session = _start(dragged);
          for (var y = bounds.top; y < bounds.bottom; y += 7) {
            for (var x = bounds.left; x < bounds.right; x += 11) {
              final p = Offset(x, y);
              final expected = dropOutcomeAt(
                _balanced,
                p,
                _path(dragged),
                _balancedState,
              );
              final got = session.hover(_balanced, p, _balancedState);
              expect(got.runtimeType, expected.runtimeType, reason: '$p');
              expect(session.outcome.label, expected.label, reason: '$p');
              expect(session.pillText, expected.label, reason: '$p');
              kinds.add(got.runtimeType);
            }
          }
        }
        expect(kinds, {
          DropInto,
          DropBetween,
          DropToSide,
          DropRefused,
          DropCancel,
        }, reason: 'the sweep met every outcome');
      },
    );

    test('pure session reads Release to cancel and commits nothing before any hover', () {
      final s = MindMapDragSession.start(_path('Time Out Market'));
      expect(s, isNotNull);
      expect(s!.dragged, [2, 1]);
      expect(s.outcome, isA<DropCancel>());
      expect(s.pillText, 'Release to cancel');
      expect(s.commit(), isNull);
    });
  });

  group('AC2 Right layout and the central node', () {
    test('pure session in Right layout no point gives To left side or To right side', () {
      final bounds = _right.bounds.inflate(200);
      for (final main in [
        'Getting there',
        'Where to stay',
        'Eat & drink',
        'See',
        'Day trips',
      ]) {
        final session = _start(main);
        for (var y = bounds.top; y < bounds.bottom; y += 9) {
          for (var x = bounds.left; x < bounds.right; x += 9) {
            final got = session.hover(_right, Offset(x, y), _rightState);
            expect(got, isNot(isA<DropToSide>()), reason: '$main at $x,$y');
            expect(
              session.pillText,
              isNot(anyOf('To left side', 'To right side')),
              reason: '$main at $x,$y',
            );
          }
        }
      }
      // Where Balanced switches Day trips to the right side, Right gives
      // A3's outcome for that point instead.
      final p = _below(40, right: true);
      final s = _hovered('Day trips', p, right: true);
      expect(
        s.pillText,
        dropOutcomeAt(_right, p, _path('Day trips'), _rightState).label,
      );
      expect(s.pillText, 'Release to cancel');
      expect(s.commit(), isNull);
      // The other outcomes still work in Right layout.
      final into = _hovered(
        'Day trips',
        _rect('Where to stay', right: true).center,
        right: true,
      );
      expect(into.pillText, 'Move into Where to stay');
    });

    test('pure session the central node cannot start a session', () {
      expect(MindMapDragSession.start(const []), isNull);
      final branch = MindMapDragSession.start(const [4]);
      expect(branch, isNotNull, reason: 'a main branch starts a drag');
      expect(branch!.dragged, [4]);
      final node = MindMapDragSession.start(const [2, 0, 1]);
      expect(node, isNotNull, reason: 'any other node starts a drag');
      expect(node!.dragged, [2, 0, 1]);
    });
  });

  group('commit: the #356 command for the outcome', () {
    test(
      'a release on Move into commits MoveInto the target as its last child',
      () {
        final s = _hovered('Time Out Market', _rect('Where to stay').center);
        final command = s.commit();
        expect(command, isA<MoveInto>());
        final move = command! as MoveInto;
        expect(move.path, [2, 1]);
        expect(move.target, [1]);
        final edit = _apply(move);
        expect(edit.changed, isTrue);
        final after = MindMapDocument.parse(lisbonTitle, edit.body);
        expect(after.mainBranches[1].children, hasLength(3));
        expect(after.mainBranches[1].children.last.text, 'Time Out Market');
        expect(
          [for (final c in after.mainBranches[2].children) c.text],
          ['Pastéis de nata'],
        );
      },
    );

    test('a release between two siblings commits MoveTo with the slot index and no side', () {
      // Re-parent: Cascais between Pastéis de nata and Time Out Market.
      final s = _hovered('Cascais', _gap('Pastéis de nata', 'Time Out Market'));
      final command = s.commit();
      expect(command, isA<MoveTo>());
      final move = command! as MoveTo;
      expect(move.path, [4, 1]);
      expect(move.parent, [2]);
      expect(move.index, 1, reason: 'D2a: the slot index before removal');
      expect(move.side, isNull);
      final after = MindMapDocument.parse(lisbonTitle, _apply(move).body);
      expect(
        [for (final c in after.mainBranches[2].children) c.text],
        ['Pastéis de nata', 'Cascais', 'Time Out Market'],
      );
    });

    test('a reorder down within the same parent passes the slot index straight through', () {
      // Tram 28 below Belém Tower: the slot before Miradouros is index 2 in
      // the current document (D2a); A2 adjusts for the removal.
      final s = _hovered('Tram 28', _gap('Belém Tower', 'Miradouros'));
      final move = s.commit()! as MoveTo;
      expect(move.path, [3, 0]);
      expect(move.parent, [3]);
      expect(move.index, 2);
      final after = MindMapDocument.parse(lisbonTitle, _apply(move).body);
      expect(
        [for (final c in after.mainBranches[3].children) c.text],
        ['Belém Tower', 'Tram 28', 'Miradouros'],
      );
    });

    test('a release between main branches on the other side commits MoveTo with that side', () {
      // L31: Day trips (left) between Getting there and Where to stay.
      final s = _hovered('Day trips', _gap('Getting there', 'Where to stay'));
      expect(s.pillText, 'Between Getting there and Where to stay');
      final move = s.commit()! as MoveTo;
      expect(move.path, [4]);
      expect(move.parent, isEmpty);
      expect(move.index, 1);
      expect(move.side, MindMapSide.right);
      final edit = _apply(move);
      final after = MindMapDocument.parse(lisbonTitle, edit.body);
      expect(after.mainBranches[1].text, 'Day trips');
      expect(edit.viewState.sides['Day trips'], MindMapSide.right);
    });

    test('a release on a side switch commits SetSide and leaves the body', () {
      final s = _hovered('Day trips', _below(40));
      final command = s.commit();
      expect(command, isA<SetSide>());
      final set = command! as SetSide;
      expect(set.path, [4]);
      expect(set.side, MindMapSide.right);
      final edit = _apply(set);
      expect(edit.body, lisbonBody(ginjinha: false));
      expect(edit.viewState.sides, {'Day trips': MindMapSide.right});
    });

    test('a release on a refusal or a cancel commits nothing', () {
      expect(
        _hovered('Eat & drink', _rect('Manteigaria').center).commit(),
        isNull,
      );
      expect(_hovered('Time Out Market', _below(40)).commit(), isNull);
    });

    test('the last hover decides the commit', () {
      final s = _hovered('Time Out Market', _rect('Where to stay').center);
      expect(s.commit(), isA<MoveInto>());
      s.hover(_balanced, _below(40), _balancedState);
      expect(s.pillText, 'Release to cancel');
      expect(s.commit(), isNull);
      s.hover(_balanced, _rect('Getting there').center, _balancedState);
      expect(s.pillText, 'Move into Getting there');
      final move = s.commit()! as MoveInto;
      expect(move.target, [0]);
    });
  });
}

