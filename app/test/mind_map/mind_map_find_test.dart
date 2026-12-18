// WI #376 (C6, Spec #349 R40, R41; rulings D11, D16): Find in map's pure
// part. `findMatches` returns the index paths whose displayed text holds the
// query (case-insensitive; folded branches and the central node included;
// the central node first, then a pre-order walk). `revealFor` drops the
// folded ancestors of a node from a view state for layout and paint only.
// The shared Find bar (the phone imports it) reaches no desktop-only code.
// Invented note text only.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_find.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

/// D1's map with Pastéis de nata folded, so Belém bakery is inside a
/// folded branch (only the view state folds; matching reads the document).
final _bakeryFolded = MindMapViewState(
  collapsed: const [
    ['Eat & drink', 'Pastéis de nata'],
  ],
);

void main() {
  group('AC1 findMatches', () {
    test('findMatches for BELEM returns Belem bakery and Belem Tower in body order', () {
      final doc = lisbonDoc(ginjinha: false);
      // The folded branch does not hide Belém bakery from Find.
      expect(_bakeryFolded.forDocument(doc).collapsed, [
        ['Eat & drink', 'Pastéis de nata'],
      ]);
      expect(findMatches(doc, 'BELÉM'), [
        [2, 0, 1],
        [3, 1],
      ]);
      expect(findMatches(doc, 'belém'), [
        [2, 0, 1],
        [3, 1],
      ]);
    });

    test('findMatches with an empty query returns no matches', () {
      final doc = lisbonDoc(ginjinha: false);
      expect(findMatches(doc, 'belém'), isNotEmpty);
      expect(findMatches(doc, ''), isEmpty);
    });

    test('findMatches walks the map in pre-order not level by level', () {
      final doc = MindMapDocument.parse(
        'Garden',
        '- Alpha\n'
            '  - Alpha seeds\n'
            '    - Alpha late\n'
            '- Beta alpha\n',
      );
      expect(findMatches(doc, 'ALPHA'), [
        [0],
        [0, 0],
        [0, 0, 0],
        [1],
      ]);
    });

    test(
      'findMatches matches the displayed text only and never a note line',
      () {
        final doc = lisbonDoc(ginjinha: false);
        // Tram 28's note line reads "Ride it early, before the queue at
        // Martim Moniz." It is not drawn on the card.
        expect(findMatches(doc, 'martim'), isEmpty);
        expect(findMatches(doc, 'tram 2'), [
          [3, 0],
        ]);
        // A task box is not part of the text.
        expect(findMatches(doc, 'friday'), [
          [1, 1],
        ]);
        expect(findMatches(doc, '[ ]'), isEmpty);
      },
    );

    test('findMatches folds case beyond ASCII', () {
      final doc = lisbonDoc(ginjinha: false);
      expect(findMatches(doc, 'GRAÇA'), [
        [3, 2, 0],
      ]);
      expect(findMatches(doc, 'são pedro'), [
        [3, 2, 2],
      ]);
    });
  });

  group('AC2 central node and wikilinks', () {
    test('the central node title matches and comes first', () {
      final doc = lisbonDoc(ginjinha: false);
      expect(findMatches(doc, 'trip TO'), [<int>[]]);
      // "Lisbon" is in the title and in the [[Lisbon stays]] link.
      expect(findMatches(doc, 'lisbon'), [
        <int>[],
        [1, 0],
      ]);
    });

    test(
      'a node with an aliased wikilink matches its alias and not its target',
      () {
        final doc = MindMapDocument.parse(
          'Weekend away',
          '- Where to stay\n'
              '  - [[Lisbon stays|where we sleep]]\n'
              '- Food\n',
        );
        expect(findMatches(doc, 'sleep'), [
          [0, 0],
        ]);
        expect(findMatches(doc, 'Lisbon'), isEmpty);
        expect(findMatches(doc, 'WHERE'), [
          [0],
          [0, 0],
        ]);
      },
    );
  });

  group('AC7 revealFor', () {
    test(
      'revealFor removes every folded ancestor and keeps the other folds',
      () {
        final state = MindMapViewState(
          layout: MindMapLayoutStyle.right,
          collapsed: const [
            ['Eat & drink'],
            ['See'],
            ['See', 'Miradouros'],
          ],
          sides: const {'See': MindMapSide.left},
        );
        final shown = revealFor(state, const ['See', 'Miradouros', 'Graça']);
        expect(shown.collapsed, [
          ['Eat & drink'],
        ]);
        expect(shown.layout, MindMapLayoutStyle.right);
        expect(shown.sides, {'See': MindMapSide.left});
        // Pure: the view state it was given is unchanged.
        expect(state.collapsed, [
          ['Eat & drink'],
          ['See'],
          ['See', 'Miradouros'],
        ]);
        expect(state.toJson(), {
          'layout': 'right',
          'collapsed': [
            ['Eat & drink'],
            ['See'],
            ['See', 'Miradouros'],
          ],
          'sides': {'See': 'left'},
        });
      },
    );

    test('revealFor keeps the fold of the node itself and drops a folded central node', () {
      final state = MindMapViewState(
        collapsed: const [
          <String>[],
          ['See'],
          ['See', 'Miradouros'],
        ],
      );
      // Miradouros is laid out once See and the central node unfold; its own
      // fold stays, so its children stay hidden.
      expect(revealFor(state, const ['See', 'Miradouros']).collapsed, [
        ['See', 'Miradouros'],
      ]);
      // The central node has no ancestors: nothing to unfold.
      expect(revealFor(state, const <String>[]).collapsed, state.collapsed);
    });

    test('revealFor lays out a match inside a folded branch', () {
      final doc = lisbonDoc(ginjinha: false);
      final state = lisbonViewState(MindMapLayoutStyle.balanced);
      final graca = nodeByText(doc, 'Graça');
      expect(
        layoutWith(doc, viewState: state).nodes.keys,
        isNot(contains(graca.indexKey)),
        reason: 'Graça is hidden under the folded Miradouros',
      );
      final shown = layoutWith(
        doc,
        viewState: revealFor(state, graca.textPath),
      );
      expect(shown.nodes.keys, contains(graca.indexKey));
      expect(
        shown.nodes.keys,
        contains(nodeByText(doc, 'Sunset kiosk').indexKey),
        reason: 'the whole of Miradouros shows while it is open for find',
      );
      // A match outside the folded branch opens nothing.
      final tower = nodeByText(doc, 'Belém Tower');
      expect(revealFor(state, tower.textPath).collapsed, state.collapsed);
    });
  });

  group('AC14 one bar for both platforms', () {
    test('the shared Find bar and Find state reach no editor note editor screen or desktop map host', () {
      const shared = [
        'lib/src/widgets/mind_map/mind_map_find_bar.dart',
        'lib/src/state/mind_map_find_state.dart',
        'lib/src/mind_map/mind_map_find.dart',
      ];
      for (final f in shared) {
        expect(File(f).existsSync(), isTrue, reason: '$f must exist');
      }
      bool forbidden(String path) =>
          path.startsWith('lib/src/widgets/editor/') ||
          path.startsWith('lib/src/screens/') ||
          path == 'lib/src/widgets/note_editor.dart' ||
          path == 'lib/src/widgets/mind_map/mind_map_view.dart' ||
          path == 'lib/src/widgets/mind_map/mind_map_note_host.dart';
      for (final start in shared) {
        final reached = _closure(start);
        for (final path in reached.keys) {
          expect(
            forbidden(path),
            isFalse,
            reason: '$start reaches $path through ${reached[path]}',
          );
        }
      }
    });
  });
}

final _importLine = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The `lib/` files [path] imports or exports, relative to `app/`.
List<String> _importsOf(String path) {
  final root = Directory.current.uri;
  final out = <String>[];
  for (final m in _importLine.allMatches(File(path).readAsStringSync())) {
    final target = m.group(1)!;
    if (target.startsWith('dart:')) continue;
    if (target.startsWith('package:open_memex_app/')) {
      out.add('lib/${target.substring('package:open_memex_app/'.length)}');
    } else if (!target.startsWith('package:')) {
      final resolved = root.resolve(path).resolve(target);
      out.add(resolved.path.substring(root.path.length));
    }
  }
  return out;
}

/// Every file reachable from [start] through imports, with the file that
/// first reached it.
Map<String, String> _closure(String start) {
  final seen = <String, String>{start: start};
  final queue = <String>[start];
  while (queue.isNotEmpty) {
    final next = queue.removeLast();
    for (final dep in _importsOf(next)) {
      if (seen.containsKey(dep) || !File(dep).existsSync()) continue;
      seen[dep] = next;
      queue.add(dep);
    }
  }
  return seen;
}
