// WI #376 (C6, Spec #349 R40-R42; fix round r1): the contracts of
// `mindMapFindSynced` and `mindMapWithoutGlow`. While the bar is open the
// current match stays on the same node when the map changes: an earlier
// sibling added or deleted never moves it to another node, and it raises no
// move (nothing is centred). The hosts read Find through the same sync, so a
// relayout that runs before Find's own listener never shows a stale match.
// A glow fading out never fades Find's looks with it. Invented text only.
import 'dart:ui' show TextRange;

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_find.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';

import '../support/mind_map_controller_rig.dart';

MindMapDocument _doc(String body) => MindMapDocument.parse('Trip', body);

/// An open bar for [query] in [doc] standing on its [index]th match.
MindMapFindState _open(MindMapDocument doc, String query, int index) =>
    MindMapFindState(
      open: true,
      query: query,
      matches: findMatches(doc, query),
      index: index,
      moves: 4,
      doc: doc,
    );

void main() {
  group('mindMapFindSynced keeps the current match on its node', () {
    // Weekend plan: See [0], Castle [0,0], Tram 28 [0,1], Eat [1],
    // Market [1,0], Stay [2]. `a` matches the central node and all but See.
    test(
      'deleting an earlier sibling keeps the current match on Tram 28',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(mindMapFindStateProvider(wi358MapId), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('a');
        find.next();
        find.next();
        final before = e.c.read(mindMapFindStateProvider(wi358MapId));
        expect(before.current, [0, 1], reason: 'Tram 28');

        e.map.run(const Delete([0, 0]));

        final s = e.c.read(mindMapFindStateProvider(wi358MapId));
        expect(s.current, [0, 0], reason: 'Tram 28 moved up, still current');
        expect(s.index, 1, reason: 'Castle is gone from the matches');
        expect(s.moves, before.moves, reason: 'a change of the map is no step');
        expect(s.open, isTrue);
        sub.close();
      },
    );

    test(
      'adding an earlier sibling keeps the current match on Tram 28',
      () async {
        final e = await wi358Map();
        final sub = e.c.listen(mindMapFindStateProvider(wi358MapId), (_, _) {});
        final find = e.c.read(mindMapFindStateProvider(wi358MapId).notifier);
        find.open();
        find.setQuery('a');
        find.next();
        find.next();
        final before = e.c.read(mindMapFindStateProvider(wi358MapId));
        expect(before.current, [0, 1], reason: 'Tram 28');

        // An empty node goes in above Castle: Castle [0,1], Tram 28 [0,2].
        e.map.run(const AddSiblingAbove([0, 0]));

        final s = e.c.read(mindMapFindStateProvider(wi358MapId));
        expect(s.current, [0, 2], reason: 'Tram 28 moved down, still current');
        expect(s.index, before.index);
        expect(s.moves, before.moves);
        sub.close();
      },
    );

    test('a repeated text keeps its place among the nodes with that text', () {
      final a = _doc('- Tram\n- Tram\n');
      final onSecond = _open(a, 'tram', 1);
      expect(onSecond.current, [1]);

      // An earlier node goes in: the second Tram is now [2].
      final inserted = mindMapFindSynced(
        onSecond,
        _doc('- Pre\n- Tram\n- Tram\n'),
      );
      expect(inserted.matches, [
        [1],
        [2],
      ]);
      expect(inserted.index, 1, reason: 'the second Tram, not the first');
      expect(inserted.current, [2]);

      // The first Tram goes: only one is left, so the last of them stays.
      final deleted = mindMapFindSynced(onSecond, _doc('- Tram\n'));
      expect(deleted.matches, [
        [0],
      ]);
      expect(deleted.index, 0);
    });

    test('a node whose ancestor was renamed is found by its index path', () {
      final a = _doc('- Tram A\n- See\n  - Tram Z\n  - Tram B2\n');
      final onB2 = _open(a, 'tram', 2);
      expect(onB2.current, [1, 1]);

      // See becomes Look (every text path under it changes), Tram Z stops
      // matching and a match is added after Tram B2.
      final b = _doc('- Tram A\n- Look\n  - Nope\n  - Tram B2\n  - Tram Y\n');
      final s = mindMapFindSynced(onB2, b);

      expect(s.matches, [
        [0],
        [1, 1],
        [1, 2],
      ]);
      expect(s.index, 1, reason: 'the same index path, not the clamped index');
      expect(s.current, [1, 1]);
    });

    test('with no node at that path the current index is clamped', () {
      final a = _doc('- Tram A\n- Tram B\n- Tram C\n');
      final onLast = _open(a, 'tram', 2);

      final s = mindMapFindSynced(onLast, _doc('- Tram A\n- Rest\n- Rest\n'));

      expect(s.matches, [
        [0],
      ]);
      expect(s.index, 0);
      expect(
        mindMapFindSynced(onLast, _doc('- Rest\n- Rest\n- Rest\n')).index,
        isNull,
        reason: 'no match left, no index',
      );
    });

    test('a closed bar, an unknown document and the same document stay', () {
      final a = _doc('- Tram\n- Tram\n');
      final b = _doc('- Pre\n- Tram\n- Tram\n');
      final open = _open(a, 'tram', 1);

      expect(mindMapFindSynced(open, a), same(open));

      final closed = MindMapFindState(
        query: 'tram',
        matches: open.matches,
        index: 1,
        doc: a,
      );
      expect(mindMapFindSynced(closed, b), same(closed));

      final unknown = MindMapFindState(
        open: true,
        query: 'tram',
        matches: open.matches,
        index: 1,
      );
      expect(mindMapFindSynced(unknown, b), same(unknown));
    });

    test('a synced state raises no move and remembers its document', () {
      final a = _doc('- Tram\n- Tram\n');
      final b = _doc('- Pre\n- Tram\n- Tram\n');

      final s = mindMapFindSynced(_open(a, 'tram', 1), b);

      expect(s.moves, 4);
      expect(s.doc, same(b));
      expect(s.open, isTrue);
      expect(s.query, 'tram');
      expect(
        mindMapFindSynced(s, b),
        same(s),
        reason: 'a second sync over the same document is a no-op',
      );
    });
  });

  group('the hosts read a stale Find through the sync', () {
    final a = _doc('- Pre\n- Tram\n- Tram\n');
    // The first Pre goes: the second Tram is now [1], the first [0].
    final b = _doc('- Tram\n- Tram\n');

    test('mindMapFindCurrentNode names the node of the new document', () {
      final stale = _open(a, 'tram', 1);
      expect(stale.current, [2], reason: 'the second Tram in [a]');

      final node = mindMapFindCurrentNode(stale, b);

      expect(node, isNotNull);
      expect(node!.indexPath, [1], reason: 'still the second Tram');
    });

    test('mindMapFindDecorations draws the new document\'s nodes', () {
      final stale = _open(a, 'tram', 1);

      final looks = mindMapFindDecorations(MindMapDecorations.none, stale, b);

      expect(looks.currentMatch, '1', reason: 'the second Tram');
      expect(looks.findMatches, {'0'});
    });
  });

  group('mindMapWithoutGlow', () {
    test('keeps every look but the glow', () {
      final d = MindMapDecorations(
        selected: '0',
        editing: '1',
        findMatches: const {'2', '3'},
        currentMatch: '4',
        matchRanges: const {'4': TextRange(start: 1, end: 3)},
        dimmed: '5',
        glow: const {'6', '7'},
      );

      final base = mindMapWithoutGlow(d);

      expect(base.glow, isEmpty);
      expect(base.selected, '0');
      expect(base.editing, '1');
      expect(base.findMatches, {'2', '3'});
      expect(base.currentMatch, '4');
      expect(base.matchRanges, {'4': const TextRange(start: 1, end: 3)});
      expect(base.dimmed, '5');
    });
  });
}
