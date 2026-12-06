// WI #376 (C6, Spec #349 R40-R42; rulings D11, D16): the contracts of Find
// in map's state and of its pure helpers that the Map view tests reach only
// through the screen: an `open` on an open bar only focuses the field, a
// closed bar reopens on its last query at the first match, the matches
// follow a changed map and stay on the current match's node, the painter's
// looks, the fold the hint names, and what revealFor, foldedAncestors and
// findNodeAt return at their edges. Invented note text only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_find.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';

import '../mind_map/mind_map_layout_fixtures.dart';
import '../support/mind_map_controller_rig.dart';

/// Weekend plan's matches for `a`: the central node, Castle, Tram 28, Eat,
/// Market and Stay (See holds no `a`).
const _aMatches = [
  <int>[],
  [0, 0],
  [0, 1],
  [1],
  [1, 0],
  [2],
];

ProviderListenable<MindMapFindState> _find() =>
    mindMapFindStateProvider(wi358MapId);

void main() {
  group('AC4 stepping and reopening', () {
    test(
      'open on an open bar only focuses the field and moves nothing',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(_find(), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('a');
        find.next();
        find.next();
        final before = e.c.read(_find());
        expect(before.index, 2);

        find.open();

        final after = e.c.read(_find());
        expect(after.open, isTrue);
        expect(after.index, 2, reason: 'the current match stays');
        expect(after.moves, before.moves, reason: 'no centring is asked for');
        expect(after.matches, before.matches);
        expect(after.focusRequest, before.focusRequest + 1);
        sub.close();
      },
    );

    test('a closed bar reopens on its last query at the first match and asks for a move', () async {
      final e = await wi358Map();
      final sub = e.c.listen(_find(), (_, _) {});
      final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
      find.open();
      find.setQuery('a');
      find.next();
      find.next();
      find.close();
      final closed = e.c.read(_find());
      expect(closed.open, isFalse);
      expect(closed.query, 'a', reason: 'the query is kept');
      expect(closed.matches, isEmpty);
      expect(closed.index, isNull);
      expect(closed.current, isNull);

      find.open();

      final again = e.c.read(_find());
      expect(again.open, isTrue);
      expect(again.matches, _aMatches);
      expect(again.index, 0, reason: 'the first match, not the old one');
      expect(again.current, <int>[]);
      expect(again.moves, closed.moves + 1);
      sub.close();
    });

    test(
      'opening a bar whose query matches nothing asks for no move',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(_find(), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('zzz');
        find.close();
        final before = e.c.read(_find()).moves;

        find.open();

        final s = e.c.read(_find());
        expect(s.matches, isEmpty);
        expect(s.index, isNull);
        expect(s.moves, before);
        sub.close();
      },
    );

    test(
      'closing a closed bar and setting the query again change nothing',
      () async {
        final e = await wi358Map();
        final states = <MindMapFindState>[];
        final sub = e.c.listen(_find(), (_, s) => states.add(s));
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.close();
        expect(states, isEmpty, reason: 'a closed bar closes to nothing');

        find.open();
        find.setQuery('a');
        final seen = states.length;
        find.setQuery('a');
        expect(states, hasLength(seen), reason: 'the same query is no change');
        sub.close();
      },
    );

    test(
      'previous from the first match wraps to the last and next wraps back',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(_find(), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('a');
        expect(e.c.read(_find()).index, 0);
        find.previous();
        expect(e.c.read(_find()).index, 5);
        find.next();
        expect(e.c.read(_find()).index, 0);
        find.next();
        expect(e.c.read(_find()).index, 1);
        sub.close();
      },
    );

    test(
      'a single match steps onto itself and still asks for a move',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(_find(), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('market');
        final s = e.c.read(_find());
        expect(s.matches, [
          [1, 0],
        ]);
        find.next();
        expect(e.c.read(_find()).index, 0);
        expect(e.c.read(_find()).moves, s.moves + 1);
        find.previous();
        expect(e.c.read(_find()).index, 0);
        expect(e.c.read(_find()).moves, s.moves + 2);
        sub.close();
      },
    );
  });

  group('AC11 the matches follow a changed map', () {
    test('a change that keeps the current match keeps its node and asks for no move', () async {
      final e = await wi358Map();
      final sub = e.c.listen(_find(), (_, _) {});
      final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
      find.open();
      find.setQuery('a');
      find.next();
      find.next();
      expect(e.c.read(_find()).current, [0, 1], reason: 'Tram 28');
      final moves = e.c.read(_find()).moves;

      // Castle stops matching: Tram 28 moves up one place.
      e.map.run(const SetText([0, 0], 'Keep'));

      final s = e.c.read(_find());
      expect(s.matches, [
        <int>[],
        [0, 1],
        [1],
        [1, 0],
        [2],
      ]);
      expect(s.index, 1);
      expect(s.current, [0, 1], reason: 'still Tram 28');
      expect(s.moves, moves, reason: 'a change of the map is no step');
      sub.close();
    });

    test('a change that drops the current match clamps the index', () async {
      final e = await wi358Map();
      final sub = e.c.listen(_find(), (_, _) {});
      final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
      find.open();
      find.setQuery('a');
      find.previous();
      expect(e.c.read(_find()).current, [2], reason: 'Stay, the last match');

      e.map.run(const SetText([2], 'Rest'));

      final s = e.c.read(_find());
      expect(s.matches, hasLength(5));
      expect(s.index, 4, reason: 'clamped to the new last match');
      expect(s.current, [1, 0]);
      sub.close();

      // The last match gone and no match left: no index at all.
      final f2 = await wi358Map();
      final sub2 = f2.c.listen(_find(), (_, _) {});
      final n2 = f2.c.read(mindMapFindStateProvider(wi358MapId).notifier);
      n2.open();
      n2.setQuery('market');
      f2.map.run(const SetText([1, 0], 'Shop'));
      expect(f2.c.read(_find()).matches, isEmpty);
      expect(f2.c.read(_find()).index, isNull);
      expect(f2.c.read(_find()).current, isNull);
      sub2.close();
    });

    test(
      'a closed bar does not look for matches while the map changes',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(_find(), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('a');
        find.close();

        e.map.run(const SetText([2], 'Rest'));

        final s = e.c.read(_find());
        expect(s.matches, isEmpty);
        expect(s.index, isNull);
        sub.close();
      },
    );
  });

  group('AC9 the painter looks', () {
    final doc = MindMapDocument.parse(
      'Trip',
      '- Alpha\n- Beta\n  - Alpha two\n- Gamma\n',
    );
    const base = MindMapDecorations(
      selected: '1',
      editing: '2',
      dimmed: '0',
      glow: {'0.0'},
    );

    MindMapFindState state({
      bool open = true,
      List<List<int>>? matches,
      int? index = 0,
    }) => MindMapFindState(
      open: open,
      query: 'alpha',
      matches: matches ?? findMatches(doc, 'alpha'),
      index: index,
    );

    test('the current match is current the others are matches and the rest passes through', () {
      final looks = mindMapFindDecorations(base, state(index: 1), doc);
      expect(looks.currentMatch, '1.0', reason: 'Alpha two');
      expect(looks.findMatches, {'0'});
      expect(looks.selected, '1');
      expect(looks.editing, '2');
      expect(looks.dimmed, '0');
      expect(looks.glow, {'0.0'});
      expect(looks.matchRanges, isEmpty);

      final first = mindMapFindDecorations(base, state(), doc);
      expect(first.currentMatch, '0');
      expect(first.findMatches, {'1.0'});
    });

    test('the central node is named c', () {
      final central = MindMapFindState(
        open: true,
        query: 'trip',
        matches: findMatches(doc, 'trip'),
        index: 0,
      );
      final looks = mindMapFindDecorations(base, central, doc);
      expect(looks.currentMatch, 'c');
      expect(looks.findMatches, isEmpty);
    });

    test('a closed bar and a bar with no match hand back the base looks', () {
      expect(
        identical(mindMapFindDecorations(base, state(open: false), doc), base),
        isTrue,
      );
      expect(
        identical(
          mindMapFindDecorations(
            base,
            state(matches: const [], index: null),
            doc,
          ),
          base,
        ),
        isTrue,
      );
    });

    test('mindMapSameFindLooks tells a moved current match and a changed set apart', () {
      MindMapDecorations looks(String? current, Set<String> others) =>
          MindMapDecorations(currentMatch: current, findMatches: others);
      expect(
        mindMapSameFindLooks(looks('0', {'1', '2'}), looks('0', {'2', '1'})),
        isTrue,
      );
      expect(
        mindMapSameFindLooks(looks('0', {'1', '2'}), looks('1', {'1', '2'})),
        isFalse,
        reason: 'another current match',
      );
      expect(
        mindMapSameFindLooks(looks('0', {'1', '2'}), looks('0', {'1'})),
        isFalse,
        reason: 'fewer other matches',
      );
      expect(
        mindMapSameFindLooks(looks('0', {'1', '2'}), looks('0', {'1', '3'})),
        isFalse,
        reason: 'same count, another match',
      );
      expect(
        mindMapSameFindLooks(MindMapDecorations.none, looks(null, {})),
        isTrue,
      );
    });
  });

  group('AC7 the folds', () {
    final doc = lisbonDoc(ginjinha: false);

    MindMapFindState onBakery({bool open = true}) => MindMapFindState(
      open: open,
      query: 'bakery',
      matches: findMatches(doc, 'bakery'),
      index: 0,
    );

    test('the hint names the outermost fold Find opened', () {
      final nested = MindMapViewState(
        collapsed: const [
          ['Eat & drink', 'Pastéis de nata'],
          ['Eat & drink'],
        ],
      );
      final fold = mindMapFindOpenedFold(onBakery(), doc, nested);
      expect(fold, isNotNull);
      expect(fold!.text, 'Eat & drink');
      expect(mindMapFindName(fold), 'Eat & drink');

      final inner = MindMapViewState(
        collapsed: const [
          ['Eat & drink', 'Pastéis de nata'],
        ],
      );
      expect(
        mindMapFindOpenedFold(onBakery(), doc, inner)!.text,
        'Pastéis de nata',
      );
    });

    test('a folded central node is the fold the hint names', () {
      final all = MindMapViewState(collapsed: const [<String>[]]);
      final fold = mindMapFindOpenedFold(onBakery(), doc, all);
      expect(identical(fold, doc.central), isTrue);
    });

    test(
      'there is no opened fold without a folded ancestor a bar or a match',
      () {
        final other = MindMapViewState(
          collapsed: const [
            ['See', 'Miradouros'],
          ],
        );
        expect(mindMapFindOpenedFold(onBakery(), doc, other), isNull);
        expect(
          mindMapFindOpenedFold(onBakery(), doc, MindMapViewState()),
          isNull,
        );
        final folded = MindMapViewState(
          collapsed: const [
            ['Eat & drink'],
          ],
        );
        expect(
          mindMapFindOpenedFold(onBakery(open: false), doc, folded),
          isNull,
          reason: 'a closed bar opens nothing',
        );
        expect(
          mindMapFindOpenedFold(
            const MindMapFindState(open: true, query: 'zzz'),
            doc,
            folded,
          ),
          isNull,
          reason: 'no current match',
        );
      },
    );

    test('mindMapFindViewState unfolds only while the bar is open on a folded match', () {
      final folded = MindMapViewState(
        collapsed: const [
          ['Eat & drink', 'Pastéis de nata'],
          ['See'],
        ],
      );
      expect(mindMapFindViewState(onBakery(), doc, folded).collapsed, [
        ['See'],
      ]);
      expect(
        identical(
          mindMapFindViewState(onBakery(open: false), doc, folded),
          folded,
        ),
        isTrue,
      );
      expect(folded.collapsed, hasLength(2), reason: 'the input is untouched');
    });

    test('revealFor returns the same view state when nothing unfolds', () {
      final state = MindMapViewState(
        collapsed: const [
          ['See'],
          ['Eat & drink', 'Pastéis de nata'],
        ],
      );
      expect(
        identical(revealFor(state, const ['Stay', 'Hostel']), state),
        isTrue,
      );
      expect(
        identical(revealFor(state, const ['Eat & drink']), state),
        isTrue,
        reason: 'a node does not unfold its own fold or its siblings',
      );
      expect(identical(revealFor(state, const <String>[]), state), isTrue);
      final none = MindMapViewState();
      expect(identical(revealFor(none, const ['See']), none), isTrue);
    });

    test('foldedAncestors lists the folded ancestors outermost first', () {
      final state = MindMapViewState(
        collapsed: const [
          ['See', 'Miradouros'],
          ['Eat & drink'],
          ['See'],
          ['See', 'Miradouros', 'Graça'],
        ],
      );
      expect(foldedAncestors(state, const ['See', 'Miradouros', 'Graça']), [
        ['See'],
        ['See', 'Miradouros'],
      ], reason: 'Graça\'s own fold and other branches do not count');
      expect(foldedAncestors(state, const ['Stay']), isEmpty);
    });

    test('findNodeAt returns the node at a path and null off the map', () {
      expect(identical(findNodeAt(doc, const []), doc.central), isTrue);
      expect(findNodeAt(doc, const [3, 1])!.text, 'Belém Tower');
      expect(findNodeAt(doc, const [99]), isNull);
      expect(findNodeAt(doc, const [-1]), isNull);
      expect(findNodeAt(doc, const [0, 99]), isNull);
      expect(
        findNodeAt(doc, [doc.central.children.length]),
        isNull,
        reason: 'one past the last child',
      );
    });

    test('mindMapSameFolds compares the folded paths', () {
      MindMapViewState folds(List<List<String>> c) =>
          MindMapViewState(collapsed: c);
      final a = folds(const [
        ['See'],
        ['Eat', 'Market'],
      ]);
      expect(mindMapSameFolds(a, a), isTrue);
      expect(
        mindMapSameFolds(
          a,
          folds(const [
            ['See'],
            ['Eat', 'Market'],
          ]),
        ),
        isTrue,
      );
      expect(mindMapSameFolds(null, null), isTrue);
      expect(mindMapSameFolds(a, null), isFalse);
      expect(mindMapSameFolds(null, a), isFalse);
      expect(
        mindMapSameFolds(
          a,
          folds(const [
            ['See'],
          ]),
        ),
        isFalse,
        reason: 'fewer folds',
      );
      expect(
        mindMapSameFolds(
          a,
          folds(const [
            ['See'],
            ['Eat'],
          ]),
        ),
        isFalse,
        reason: 'a shorter path',
      );
      expect(
        mindMapSameFolds(
          a,
          folds(const [
            ['See'],
            ['Eat', 'Shop'],
          ]),
        ),
        isFalse,
        reason: 'another node at the end of a path',
      );
    });
  });
}
