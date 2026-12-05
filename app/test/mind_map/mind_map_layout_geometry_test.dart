// WI #357 (Spec #349 R34-R39, TD5; ruling D3): layoutMindMap's placement
// rules. Property tests run 200 generated trees per layout (fixed seeds);
// the board tests pin the desktop numbers against D1 (Balanced, drawn at
// 90%) and D2 (Right, 100%), positions from the Sketch file.

import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import 'mind_map_layout_fixtures.dart';

const _seeds = 200;

/// Every generated map in both layouts.
Iterable<(GeneratedMap, MindMapLayout)> _generated() sync* {
  for (final style in MindMapLayoutStyle.values) {
    for (var seed = 0; seed < _seeds; seed++) {
      final g = generatedMap(seed, style);
      yield (g, layoutWith(g.doc, viewState: g.viewState));
    }
  }
}

/// Whether [node] is hidden under a folded ancestor (or a folded central).
bool _hidden(MindMapDocument doc, MindMapViewState vs, MindMapNode node) {
  final resolved = vs.forDocument(doc);
  var parent = doc.central;
  for (final i in node.indexPath) {
    if (resolved.isFolded(parent)) return true;
    parent = parent.children[i];
  }
  return false;
}

/// The four-branch map of AC 5: weights 4, 1, 2 and 3 in body order.
const _weightsBody =
    '- Alpha\n'
    '  - a one\n'
    '  - a two\n'
    '  - a three\n'
    '- Bravo\n'
    '- Charlie\n'
    '  - c one\n'
    '- Delta\n'
    '  - d one\n'
    '    - d deep\n';

MindMapSide _sideOf(MindMapLayout l, MindMapDocument d, String text) =>
    cardOf(l, d, text).side;

/// D2 (Right layout, 100%): card top-left and width per text; width null
/// where the card holds more than text (task box, chip, marker, badge).
const _d2Central = (511.41, 463.0);
const _d2Cards = <(String, double, double, double?)>[
  ('Trip to Lisbon', 511.41, 463.0, 184.8),
  ('Getting there', 744.19, 205.0, 135.09),
  ('Flights booked', 923.30, 186.0, null),
  ('Metro from airport', 923.30, 230.0, 157.59),
  ('Where to stay', 744.19, 305.0, 135.09),
  ('Lisbon stays', 923.30, 286.0, null),
  ('Book by Friday', 923.30, 330.0, null),
  ('Eat & drink', 744.19, 449.0, 118.0),
  ('Pastéis de nata', 906.19, 408.0, 135.30),
  ('Manteigaria', 1085.48, 386.0, 105.59),
  ('Belém bakery', 1085.48, 430.0, 113.0),
  ('Time Out Market', 906.19, 474.0, 135.30),
  ('Ginjinha in Rossio', 906.19, 518.0, 157.59),
  ('See', 744.19, 615.0, 49.59),
  ('Tram 28', 837.80, 574.0, null),
  ('Belém Tower', 837.80, 618.0, 105.59),
  ('Miradouros', 837.80, 662.0, null),
  ('Day trips', 744.19, 737.0, 100.89),
  ('Sintra', 889.09, 718.0, 68.50),
  ('Pena Palace', 1001.69, 718.0, 105.59),
  ('Cascais', 889.09, 762.0, 75.89),
];

/// D1 (Balanced, drawn at 90%): the inner-edge x (left edge on the right
/// side, right edge on the left side) and top per text. Pastéis de nata is
/// drawn lifted (selected); its slot is 2 px (1.8 at 90%) lower.
const _d1Central = (730.74, 465.70);
const _d1Cards = <(String, double, double)>[
  ('Getting there', 940.24, 363.10),
  ('Flights booked', 1101.44, 346.0),
  ('Metro from airport', 1101.44, 385.60),
  ('Where to stay', 940.24, 453.10),
  ('Lisbon stays', 1101.44, 436.0),
  ('Book by Friday', 1101.44, 475.60),
  ('Eat & drink', 940.24, 562.90),
  ('Pastéis de nata', 1086.04, 545.80),
  ('Manteigaria', 1247.41, 526.0),
  ('Belém bakery', 1247.41, 565.60),
  ('Time Out Market', 1086.04, 605.20),
  ('See', 687.52, 427.90),
  ('Tram 28', 603.19, 391.0),
  ('Belém Tower', 603.29, 430.60),
  ('Miradouros', 603.29, 470.20),
  ('Day trips', 687.52, 537.70),
  ('Sintra', 557.04, 520.60),
  ('Pena Palace', 455.77, 520.60),
  ('Cascais', 557.02, 560.20),
];

/// Text widths that make the boards' plain cards (card = 13 + text + 13;
/// central 26.8 each side).
Map<String, double> _boardTextWidths() => {
  for (final (text, _, _, w) in _d2Cards)
    if (w != null) text: w - (text == lisbonTitle ? 53.6 : 26),
  'Flights booked': 89,
  'Book by Friday': 90,
  'Lisbon stays': 76,
  'Tram 28': 50.89,
  'Miradouros': 69,
};

void main() {
  test('laying out the same map twice gives equal rects for every node', () {
    for (final style in MindMapLayoutStyle.values) {
      for (var seed = 0; seed < 40; seed++) {
        final g = generatedMap(seed, style);
        final measure = FakeMeasure();
        final measurer = MindMapMeasurer(measure.call);
        final vs = g.viewState.forDocument(g.doc);
        final a = layoutMindMap(g.doc, vs, MindMapMetrics.desktop, measurer);
        final b = layoutMindMap(g.doc, vs, MindMapMetrics.desktop, measurer);
        final c = layoutWith(g.doc, viewState: g.viewState);
        expect(a.nodes, isNotEmpty, reason: 'seed $seed');
        expect(b.nodes.keys, a.nodes.keys, reason: 'seed $seed');
        expect(c.nodes.keys, a.nodes.keys, reason: 'seed $seed');
        for (final key in a.nodes.keys) {
          expect(b.nodes[key]!.rect, a.nodes[key]!.rect, reason: key);
          expect(c.nodes[key]!.rect, a.nodes[key]!.rect, reason: key);
        }
        expect(b.bounds, a.bounds);
      }
    }
  });

  test('no two visible cards overlap over 200 generated trees in both layouts', () {
    var maps = 0;
    var pairs = 0;
    for (final (g, layout) in _generated()) {
      maps++;
      // Every visible node is laid out; no hidden one is.
      for (final node in [g.doc.central, ...g.doc.nodes]) {
        expect(
          layout.nodes.containsKey(node.indexKey),
          !_hidden(g.doc, g.viewState, node),
          reason: 'seed ${g.seed} ${g.viewState.layout.name} ${node.indexKey}',
        );
      }
      final cards = layout.nodes.values.toList();
      for (var i = 0; i < cards.length; i++) {
        expect(cards[i].rect.width, greaterThan(0));
        expect(cards[i].rect.height, greaterThan(0));
        expect(layout.bounds.expandToInclude(cards[i].rect), layout.bounds);
        for (var j = i + 1; j < cards.length; j++) {
          pairs++;
          final overlap = cards[i].rect.intersect(cards[j].rect);
          expect(
            overlap.width > 0.01 && overlap.height > 0.01,
            isFalse,
            reason:
                'seed ${g.seed} ${g.viewState.layout.name}: '
                '${cards[i].key} ${cards[i].rect} / ${cards[j].key} ${cards[j].rect}',
          );
        }
      }
    }
    expect(maps, 2 * _seeds);
    expect(pairs, greaterThan(10000));
  });

  test('each parent is vertically centred on its stacked children', () {
    for (final (g, layout) in _generated()) {
      final why = 'seed ${g.seed} ${g.viewState.layout.name}';
      expect(layout.nodes, isNotEmpty, reason: why);
      for (final parentLayout in layout.nodes.values) {
        final parent = parentLayout.node;
        final children = [
          for (final c in parent.children) ?layout.nodes[c.indexKey],
        ];
        if (children.isEmpty) continue;
        for (final side in MindMapSide.values) {
          final stack = [
            for (final c in children)
              if (c.side == side) c,
          ];
          if (stack.isEmpty) continue;
          // Stacked top to bottom in body order, inner edges in one column.
          for (var i = 1; i < stack.length; i++) {
            expect(
              stack[i].rect.top,
              greaterThan(stack[i - 1].rect.bottom),
              reason: '$why ${stack[i].key}',
            );
            final inner = side == MindMapSide.right
                ? (stack[i].rect.left, stack[0].rect.left)
                : (stack[i].rect.right, stack[0].rect.right);
            expect(inner.$1, closeTo(inner.$2, 0.01), reason: why);
          }
          // The children block (their subtrees) is centred on the parent.
          final top = subtreeExtent(layout, stack.first.node).top;
          final bottom = subtreeExtent(layout, stack.last.node).bottom;
          expect(
            (top + bottom) / 2,
            closeTo(parentLayout.rect.center.dy, 0.01),
            reason: '$why under ${parent.indexKey} ($side)',
          );
        }
      }
    }
  });

  test('board D2 places every card where the board draws it', () {
    final doc = lisbonDoc();
    final layout = layoutWith(
      doc,
      viewState: lisbonViewState(MindMapLayoutStyle.right),
      measure: FakeMeasure(widths: _boardTextWidths()),
    );
    final central = cardOf(layout, doc, lisbonTitle).rect;
    for (final (text, x, y, w) in _d2Cards) {
      final r = cardOf(layout, doc, text).rect;
      expect(
        r.left - central.left,
        closeTo(x - _d2Central.$1, 0.25),
        reason: text,
      );
      expect(
        r.top - central.top,
        closeTo(y - _d2Central.$2, 0.25),
        reason: text,
      );
      if (w != null) expect(r.width, closeTo(w, 0.25), reason: text);
    }
    // Card heights by role (desktop 54 / 38 / 32).
    expect(central.height, closeTo(54, 0.01));
    expect(cardOf(layout, doc, 'See').rect.height, closeTo(38, 0.01));
    expect(cardOf(layout, doc, 'Sintra').rect.height, closeTo(32, 0.01));
  });

  test('board D1 places every card where the board draws it', () {
    final doc = lisbonDoc(ginjinha: false);
    final layout = layoutWith(
      doc,
      viewState: lisbonViewState(MindMapLayoutStyle.balanced),
      measure: FakeMeasure(widths: _boardTextWidths()),
    );
    final central = cardOf(layout, doc, lisbonTitle).rect;
    for (final (text, x, y) in _d1Cards) {
      final card = cardOf(layout, doc, text);
      final inner = card.side == MindMapSide.right
          ? card.rect.left
          : card.rect.right;
      final left = x < _d1Central.$1;
      expect(
        card.side,
        left ? MindMapSide.left : MindMapSide.right,
        reason: text,
      );
      expect(
        inner - central.left,
        closeTo((x - _d1Central.$1) / 0.9, 0.35),
        reason: text,
      );
      expect(
        card.rect.top - central.top,
        closeTo((y - _d1Central.$2) / 0.9, 0.35),
        reason: text,
      );
    }
  });

  test('connectors run from the parent outer edge to the child inner edge', () {
    final doc = lisbonDoc(ginjinha: false);
    final layout = layoutWith(
      doc,
      viewState: lisbonViewState(MindMapLayoutStyle.balanced),
    );
    expect(layout.nodes, isNotEmpty);
    for (final card in layout.nodes.values) {
      if (card.node == doc.central) {
        expect(card.connector, isEmpty);
        continue;
      }
      final parentNode = card.node.indexPath.length == 1
          ? doc.central
          : nodeAt(
              doc,
              card.node.indexPath.sublist(0, card.node.indexPath.length - 1),
            );
      final parent = layout.nodes[parentNode.indexKey]!.rect;
      final right = card.side == MindMapSide.right;
      final c = card.connector;
      expect(c, hasLength(4), reason: card.key);
      expect(c[0].dx, closeTo(right ? parent.right : parent.left, 0.01));
      expect(c[0].dy, closeTo(parent.center.dy, 0.01));
      expect(c[3].dx, closeTo(right ? card.rect.left : card.rect.right, 0.01));
      expect(c[3].dy, closeTo(card.rect.center.dy, 0.01));
      // The elbow is vertical, at the gap's middle.
      expect(c[1].dy, closeTo(c[0].dy, 0.01));
      expect(c[2].dy, closeTo(c[3].dy, 0.01));
      expect(c[1].dx, closeTo(c[2].dx, 0.01));
      expect(c[1].dx, closeTo((c[0].dx + c[3].dx) / 2, 0.01), reason: card.key);
    }
  });

  group('Balanced split (R35, L31)', () {
    test('main branches weighing 4 1 2 3 split two right and two left in body order', () {
      final doc = MindMapDocument.parse('Weights', _weightsBody);
      for (final collapsed in [
        const <List<String>>[],
        const [
          ['Alpha'],
        ],
      ]) {
        final layout = layoutWith(
          doc,
          viewState: MindMapViewState(collapsed: collapsed),
        );
        final why = 'collapsed $collapsed';
        expect(_sideOf(layout, doc, 'Alpha'), MindMapSide.right, reason: why);
        expect(_sideOf(layout, doc, 'Bravo'), MindMapSide.right, reason: why);
        expect(_sideOf(layout, doc, 'Charlie'), MindMapSide.left, reason: why);
        expect(_sideOf(layout, doc, 'Delta'), MindMapSide.left, reason: why);
        expect(
          cardOf(layout, doc, 'Alpha').rect.top,
          lessThan(cardOf(layout, doc, 'Bravo').rect.top),
        );
        expect(
          cardOf(layout, doc, 'Charlie').rect.top,
          lessThan(cardOf(layout, doc, 'Delta').rect.top),
        );
        // Descendants grow on their main branch's side.
        expect(_sideOf(layout, doc, 'd deep'), MindMapSide.left);
      }
      // Folding hides Alpha's children but keeps their weight.
      final folded = layoutWith(
        doc,
        viewState: const MindMapViewState(
          collapsed: [
            ['Alpha'],
          ],
        ),
      );
      expect(
        folded.nodes.containsKey(nodeByText(doc, 'a one').indexKey),
        isFalse,
      );
    });

    test('a tie in the Balanced split gives the right side more', () {
      final doc = MindMapDocument.parse('Ties', '- One\n- Two\n- Three\n');
      final layout = layoutWith(doc);
      expect(_sideOf(layout, doc, 'One'), MindMapSide.right);
      expect(_sideOf(layout, doc, 'Two'), MindMapSide.right);
      expect(_sideOf(layout, doc, 'Three'), MindMapSide.left);
    });

    test('a side override is counted on its side in the Balanced split', () {
      // Alpha (2, pinned left) | Bravo 1, Charlie 1, Delta 2 unpinned: right
      // 2 vs left 4 and right 4 vs left 2 tie; the right side gets more.
      final doc = MindMapDocument.parse(
        'Pins',
        '- Alpha\n  - a one\n- Bravo\n- Charlie\n- Delta\n  - d one\n',
      );
      final layout = layoutWith(
        doc,
        viewState: const MindMapViewState(sides: {'Alpha': MindMapSide.left}),
      );
      expect(_sideOf(layout, doc, 'Alpha'), MindMapSide.left);
      for (final t in ['Bravo', 'Charlie', 'Delta']) {
        expect(_sideOf(layout, doc, t), MindMapSide.right, reason: t);
      }
      // Without the pin, weights 2 1 1 2 split 3 vs 3.
      final plain = layoutWith(doc);
      expect(_sideOf(plain, doc, 'Alpha'), MindMapSide.right);
      expect(_sideOf(plain, doc, 'Bravo'), MindMapSide.right);
      expect(_sideOf(plain, doc, 'Charlie'), MindMapSide.left);
      expect(_sideOf(plain, doc, 'Delta'), MindMapSide.left);
    });
  });

  test(
    'a sides entry pins a branch left in Balanced and Right layout ignores it',
    () {
      final doc = MindMapDocument.parse('Sides', '- Alpha\n- Bravo\n');
      const pinned = {'Alpha': MindMapSide.left};
      final balanced = layoutWith(
        doc,
        viewState: const MindMapViewState(sides: pinned),
      );
      expect(_sideOf(balanced, doc, 'Alpha'), MindMapSide.left);
      expect(_sideOf(balanced, doc, 'Bravo'), MindMapSide.right);
      // A right pin holds too.
      final rightPin = layoutWith(
        doc,
        viewState: const MindMapViewState(
          sides: {'Bravo': MindMapSide.left, 'Alpha': MindMapSide.right},
        ),
      );
      expect(_sideOf(rightPin, doc, 'Alpha'), MindMapSide.right);
      expect(_sideOf(rightPin, doc, 'Bravo'), MindMapSide.left);

      const vs = MindMapViewState(
        layout: MindMapLayoutStyle.right,
        sides: pinned,
      );
      final right = layoutWith(doc, viewState: vs);
      expect(right.style, MindMapLayoutStyle.right);
      expect(_sideOf(right, doc, 'Alpha'), MindMapSide.right);
      expect(_sideOf(right, doc, 'Bravo'), MindMapSide.right);
      expect(vs.sides, pinned, reason: 'stored sides untouched');
      expect(vs.forDocument(doc).sides, pinned);
    },
  );

  test('left side children grow to the left of their parent', () {
    final doc = lisbonDoc(ginjinha: false);
    final layout = layoutWith(
      doc,
      viewState: lisbonViewState(MindMapLayoutStyle.balanced),
    );
    final central = cardOf(layout, doc, lisbonTitle).rect;
    final dayTrips = cardOf(layout, doc, 'Day trips');
    final sintra = cardOf(layout, doc, 'Sintra');
    final pena = cardOf(layout, doc, 'Pena Palace');
    expect(dayTrips.side, MindMapSide.left);
    expect(sintra.side, MindMapSide.left);
    expect(dayTrips.rect.right, closeTo(central.left - 48, 0.01));
    expect(sintra.rect.right, closeTo(dayTrips.rect.left - 44, 0.01));
    expect(pena.rect.right, closeTo(sintra.rect.left - 44, 0.01));
    // The right side mirrors it.
    final eat = cardOf(layout, doc, 'Eat & drink');
    final pasteis = cardOf(layout, doc, 'Pastéis de nata');
    expect(eat.side, MindMapSide.right);
    expect(eat.rect.left, closeTo(central.right + 48, 0.01));
    expect(pasteis.rect.left, closeTo(eat.rect.right + 44, 0.01));
  });

  group('folds (R39)', () {
    test('a folded node hides its descendants and counts them nested once', () {
      final doc = lisbonDoc();
      // São Pedro folded inside folded Miradouros: still counted once.
      final layout = layoutWith(
        doc,
        viewState: const MindMapViewState(
          collapsed: [
            ['See', 'Miradouros'],
            ['See', 'Miradouros', 'São Pedro de Alcântara'],
          ],
        ),
      );
      final miradouros = cardOf(layout, doc, 'Miradouros');
      expect(miradouros.hiddenCount, 4);
      for (final hidden in descendantsOf(miradouros.node)) {
        expect(
          layout.nodes.containsKey(hidden.indexKey),
          isFalse,
          reason: hidden.text,
        );
      }
      expect(cardOf(layout, doc, 'Belém Tower').hiddenCount, 0);
      expect(cardOf(layout, doc, 'See').hiddenCount, 0);
      // Unfolded, nothing is hidden.
      final open = layoutWith(doc);
      expect(cardOf(open, doc, 'Miradouros').hiddenCount, 0);
      expect(cardOf(open, doc, 'Sunset kiosk').depth, 4);
    });

    test('a folded central node hides every main branch', () {
      final doc = lisbonDoc();
      final layout = layoutWith(
        doc,
        viewState: const MindMapViewState(collapsed: [<String>[]]),
      );
      expect(layout.nodes.keys, ['c']);
      expect(layout.nodes['c']!.hiddenCount, doc.nodes.length);
    });

    test('every folded generated node counts its descendants', () {
      var folds = 0;
      for (final (g, layout) in _generated()) {
        final vs = g.viewState.forDocument(g.doc);
        for (final card in layout.nodes.values) {
          final expected = vs.isFolded(card.node)
              ? descendantsOf(card.node).length
              : 0;
          if (expected > 0) folds++;
          expect(
            card.hiddenCount,
            expected,
            reason: 'seed ${g.seed} ${card.key}',
          );
        }
      }
      expect(folds, greaterThan(20));
    });
  });

  test(
    'branch colours cycle through the five hues and descendants inherit them',
    () {
      expect(OmColors.branchSky, const Color(0xFF7AA2FF));
      expect(OmColors.branchAmber, const Color(0xFFFFD27A));
      expect(OmColors.branchCoral, const Color(0xFFFF9F80));
      expect(OmColors.branchOrchid, const Color(0xFFF0A0D8));
      expect(OmColors.branchCyan, const Color(0xFF62BFF0));
      expect(OmColors.branchHues, [
        OmColors.branchSky,
        OmColors.branchAmber,
        OmColors.branchCoral,
        OmColors.branchOrchid,
        OmColors.branchCyan,
      ]);
      final doc = MindMapDocument.parse(
        'Hues',
        '- B0\n- B1\n- B2\n- B3\n- B4\n'
            '- B5\n  - child\n    - grandchild\n      - deep\n- B6\n',
      );
      final layout = layoutWith(doc);
      for (var i = 0; i < 7; i++) {
        expect(cardOf(layout, doc, 'B$i').colorIndex, i % 5, reason: 'B$i');
      }
      expect(
        OmColors.branchHues[cardOf(layout, doc, 'B5').colorIndex],
        OmColors.branchSky,
      );
      final deep = cardOf(layout, doc, 'deep');
      expect(deep.depth, 4);
      expect(cardOf(layout, doc, 'grandchild').depth, 3);
      expect(cardOf(layout, doc, 'grandchild').colorIndex, 0);
      expect(deep.colorIndex, 0);
      expect(cardOf(layout, doc, 'Hues').colorIndex, -1);
      // Roles by depth.
      expect(cardOf(layout, doc, 'Hues').role, MindMapRole.central);
      expect(cardOf(layout, doc, 'B5').role, MindMapRole.mainBranch);
      expect(cardOf(layout, doc, 'child').role, MindMapRole.node);
    },
  );

  test('a node whose text is taller than its card grows the card to fit', () {
    final doc = MindMapDocument.parse(
      'Tall',
      '- Alpha\n  - Bravo\n  - Charlie\n',
    );
    final layout = layoutWith(doc, measure: FakeMeasure(scale: 3));
    for (final t in ['Bravo', 'Charlie']) {
      // 16 x 3 = 48 of text in a 32 card.
      expect(
        cardOf(layout, doc, t).rect.height,
        greaterThanOrEqualTo(48),
        reason: t,
      );
    }
    final bravo = cardOf(layout, doc, 'Bravo').rect;
    final charlie = cardOf(layout, doc, 'Charlie').rect;
    expect(charlie.top - bravo.bottom, closeTo(12, 0.01));
    expect(max(bravo.width, charlie.width), greaterThan(7 * 7 * 3));
  });
}

/// The node at [path] under the central node.
MindMapNode nodeAt(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    node = node.children[i];
  }
  return node;
}
