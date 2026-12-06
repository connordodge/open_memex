// Shared fixtures for WI #357's layout, drop and paint tests: the boards' map
// (D1/D2 "Trip to Lisbon", invented travel notes), a counting fake measurer,
// generated trees for the property tests (fixed seeds), and lookups.

import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

const lisbonTitle = 'Trip to Lisbon';

/// Board D2's map (Right layout): D1's plus "Ginjinha in Rossio". The
/// Miradouros branch holds four hidden descendants, one nested (D3-08's
/// `Miradouros +4`); Tram 28 has a note line (D3-09).
String lisbonBody({bool ginjinha = true}) =>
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
    '${ginjinha ? '  - Ginjinha in Rossio\n' : ''}'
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

MindMapDocument lisbonDoc({bool ginjinha = true}) =>
    MindMapDocument.parse(lisbonTitle, lisbonBody(ginjinha: ginjinha));

/// D1/D2's view state: Miradouros folded.
MindMapViewState lisbonViewState(MindMapLayoutStyle style) => MindMapViewState(
  layout: style,
  collapsed: const [
    ['See', 'Miradouros'],
  ],
);

/// The text of [node] as drawn (link runs by their display text).
String displayText(MindMapNode node) => node.displayRuns.isEmpty
    ? node.text
    : node.displayRuns.map((r) => r.text).join();

/// A fake measure: width 7 per character (min 10), height by role. Records
/// every call in [calls] as `text|role`.
class FakeMeasure {
  FakeMeasure({this.scale = 1, this.widths = const {}});

  final double scale;

  /// Fixed text widths (at scale 1) by text; others are 7 per character.
  final Map<String, double> widths;
  final List<String> calls = [];

  Size call(String text, MindMapRole role) {
    calls.add('$text|${role.name}');
    final w = widths[text] ?? max(10.0, 7.0 * text.length);
    final h = switch (role) {
      MindMapRole.central => 26.0,
      MindMapRole.mainBranch => 18.0,
      MindMapRole.node => 16.0,
    };
    return Size(w * scale, h * scale);
  }

  /// The texts measured, without roles.
  List<String> get texts => [for (final c in calls) c.split('|').first];
}

/// Lays out [doc] with a fresh fake measurer.
MindMapLayout layoutWith(
  MindMapDocument doc, {
  MindMapViewState viewState = const MindMapViewState(),
  MindMapMetrics? metrics,
  FakeMeasure? measure,
}) => layoutMindMap(
  doc,
  viewState.forDocument(doc),
  metrics ?? MindMapMetrics.desktop,
  MindMapMeasurer((measure ?? FakeMeasure()).call),
);

/// The first node whose text is [text] (the central node for its title).
MindMapNode nodeByText(MindMapDocument doc, String text) {
  if (doc.central.text == text) return doc.central;
  return doc.nodes.firstWhere(
    (n) => n.text == text || displayText(n) == text,
    orElse: () => throw TestFailure('no node "$text"'),
  );
}

/// The layout of the node with [text]; fails the test when it is not laid
/// out (never a null check).
MindMapNodeLayout cardOf(
  MindMapLayout layout,
  MindMapDocument doc,
  String text,
) {
  final key = nodeByText(doc, text).indexKey;
  expect(layout.nodes.keys, contains(key), reason: '"$text" is laid out');
  return layout.nodes[key]!;
}

/// Every node under [node] (not itself), depth first.
Iterable<MindMapNode> descendantsOf(MindMapNode node) sync* {
  for (final child in node.children) {
    yield child;
    yield* descendantsOf(child);
  }
}

/// A generated map for the property tests.
class GeneratedMap {
  GeneratedMap(this.seed, this.doc, this.viewState);

  final int seed;
  final MindMapDocument doc;
  final MindMapViewState viewState;
}

/// A random tree from [seed]: 1-28 nodes, depth up to 5, unique texts of
/// random length, random folds (central included, rarely) and random side
/// overrides, in [style].
GeneratedMap generatedMap(int seed, MindMapLayoutStyle style) {
  final random = Random(seed);
  final target = 1 + random.nextInt(28);
  final lines = <String>[];
  final paths = <List<String>>[];
  final mainTexts = <String>[];
  var count = 0;
  void grow(int depth, List<String> path) {
    final fan = depth == 0 ? 1 + random.nextInt(7) : random.nextInt(4);
    for (var i = 0; i < fan && count < target; i++) {
      count++;
      final word = String.fromCharCodes([
        for (var k = 0; k < 2 + random.nextInt(14); k++)
          0x61 + random.nextInt(26),
      ]);
      final text = 'n$count $word';
      lines.add('${'  ' * depth}- $text');
      final here = [...path, text];
      paths.add(here);
      if (depth == 0) mainTexts.add(text);
      if (depth < 4 && random.nextDouble() < 0.55) grow(depth + 1, here);
    }
  }

  grow(0, const []);
  final collapsed = <List<String>>[
    for (final p in paths)
      if (random.nextDouble() < 0.15) p,
    if (random.nextDouble() < 0.03) const <String>[],
  ];
  final sides = <String, MindMapSide>{
    for (final t in mainTexts)
      if (random.nextDouble() < 0.3)
        t: random.nextBool() ? MindMapSide.left : MindMapSide.right,
  };
  final doc = MindMapDocument.parse('Seed $seed', '${lines.join('\n')}\n');
  return GeneratedMap(
    seed,
    doc,
    MindMapViewState(layout: style, collapsed: collapsed, sides: sides),
  );
}

/// The union of [key]'s card and every visible descendant's card.
Rect subtreeExtent(MindMapLayout layout, MindMapNode node) {
  var r = layout.nodes[node.indexKey]!.rect;
  for (final d in descendantsOf(node)) {
    final l = layout.nodes[d.indexKey];
    if (l != null) r = r.expandToInclude(l.rect);
  }
  return r;
}

/// D2 (Right layout, 100%): card top-left and width per text; width null
/// where the card holds more than text (task box, chip, marker, badge).
const boardD2Central = (511.41, 463.0);
const boardD2Cards = <(String, double, double, double?)>[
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

/// Text widths that make the boards' plain cards (card = 13 + text + 13;
/// central 26.8 each side).
Map<String, double> boardTextWidths() => {
  for (final (text, _, _, w) in boardD2Cards)
    if (w != null) text: w - (text == lisbonTitle ? 53.6 : 26),
  'Flights booked': 89,
  'Book by Friday': 90,
  'Lisbon stays': 76,
  'Tram 28': 50.89,
  'Miradouros': 69,
};
