// WI #360 (A6, Spec #349 R29, ruling D13): arrow navigation is a pure
// function over A3's layout, `neighbour(layout, path, direction)`. Board
// D1's map (Balanced: Getting there, Where to stay and Eat & drink on the
// right, See and Day trips on the left; Miradouros 3.2 folded) laid out
// with the fake measurer, and the same map in Right layout.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_navigation.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

MindMapLayout _layout(MindMapLayoutStyle style) =>
    layoutWith(lisbonDoc(ginjinha: false), viewState: lisbonViewState(style));

List<int> _path(String key) =>
    key == 'c' ? const [] : [for (final p in key.split('.')) int.parse(p)];

String? _key(List<int>? path) =>
    path == null ? null : (path.isEmpty ? 'c' : path.join('.'));

const _up = MindMapDirection.up;
const _down = MindMapDirection.down;
const _left = MindMapDirection.left;
const _right = MindMapDirection.right;

void main() {
  group('AC5 arrow navigation over the layout (R29)', () {
    final balanced = _layout(MindMapLayoutStyle.balanced);

    test(
      'the D1 fixture puts Getting there on the right and See on the left',
      () {
        // The rows below rely on this split (A3's Balanced layout).
        for (final k in ['0', '0.1', '1', '2', '2.1']) {
          expect(balanced.nodes[k]!.side, MindMapSide.right, reason: k);
        }
        for (final k in ['3', '3.0', '3.2', '4', '4.0']) {
          expect(balanced.nodes[k]!.side, MindMapSide.left, reason: k);
        }
        expect(balanced.nodes['3.2.0'], isNull, reason: 'Miradouros is folded');
      },
    );

    // (from, direction, expected or null for none).
    final rows = <(String, MindMapDirection, String?)>[
      // Up and down move between siblings.
      ('0.0', _down, '0.1'),
      ('0.1', _up, '0.0'),
      ('3.0', _down, '3.1'),
      ('3.1', _up, '3.0'),
      ('0', _down, '1'),
      ('1', _up, '0'),
      ('3', _down, '4'),
      ('4', _up, '3'),
      // At the ends: the nearest visible node below or above on that side.
      ('0.1', _down, '1.0'),
      ('1.0', _up, '0.1'),
      ('3.2', _down, '4.0'),
      // The last (first) main branch of a side has no sibling on its side:
      // the next one over is on the other side, and its own children below
      // (above) it are not "the nearest node".
      ('2', _down, null),
      ('3', _up, null),
      ('4', _down, null),
      ('2.0.1', _down, '2.1'),
      // Nothing above the topmost node of a side.
      ('0.0', _up, null),
      ('3.0', _up, null),
      // Right side: left goes toward the central node, right into the
      // first visible child.
      ('0.1', _left, '0'),
      ('0', _left, 'c'),
      ('0', _right, '0.0'),
      ('2.0', _right, '2.0.0'),
      ('0.0', _right, null),
      // Left side, mirrored.
      ('3.0', _right, '3'),
      ('3', _right, 'c'),
      ('3', _left, '3.0'),
      ('4', _left, '4.0'),
      ('4.0', _left, '4.0.0'),
      ('3.0', _left, null),
      // A folded node has no visible child to go into.
      ('3.2', _left, null),
      // From the central node: the first right / left main branch.
      ('c', _right, '0'),
      ('c', _left, '3'),
    ];
    test('arrow neighbours on the D1 fixture follow the R29 table', () {
      final wrong = <String>[];
      for (final (from, direction, to) in rows) {
        final got = _key(neighbour(balanced, _path(from), direction));
        if (got != to) wrong.add('$from ${direction.name}: $got, not $to');
      }
      expect(wrong, isEmpty);
    });

    test('arrows never select a node folded away', () {
      final visible = balanced.nodes.keys.toSet();
      var moves = 0;
      for (final from in visible) {
        for (final d in MindMapDirection.values) {
          final to = _key(neighbour(balanced, _path(from), d));
          if (to == null) continue;
          moves++;
          expect(visible, contains(to), reason: '$from ${d.name} -> $to');
          expect(to, isNot(from), reason: 'a move goes somewhere');
        }
      }
      // Every visible node but the central one has a way back toward it.
      expect(moves, greaterThanOrEqualTo(visible.length - 1));
    });

    test('in Right layout left from the central node goes nowhere and down skips to the nearest node below', () {
      final right = _layout(MindMapLayoutStyle.right);
      expect(_key(neighbour(right, const [], _left)), isNull);
      expect(_key(neighbour(right, const [], _right)), '0');
      expect(_key(neighbour(right, _path('2.1'), _down)), '3.0');
      expect(_key(neighbour(right, _path('3.2'), _down)), '4.0');
      expect(_key(neighbour(right, _path('3.0'), _left)), '3');
      expect(_key(neighbour(right, _path('3.2'), _right)), isNull);
    });

    test('a path not in the layout goes nowhere', () {
      expect(neighbour(balanced, _path('3.2.0'), _down), isNull);
      expect(neighbour(balanced, _path('9'), _up), isNull);
    });
  });
}
