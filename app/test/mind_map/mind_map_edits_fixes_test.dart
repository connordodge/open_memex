// WI #356 verify, fix round 1: pins for the review r1 fixes. Link markup the
// shared WIKILINK_RE can carry, trees that survive byte-for-byte edits of
// siblings indented differently (A1 parses by content column), and numbered
// markers that widen or narrow (9. to 10.) taking their children and note
// along. Spec #349 R12, R21, R29.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

/// The text path of every node of [body], in body order.
List<List<String>> _paths(String body) => [
  for (final n in parseMap(body).nodes) n.textPath,
];

/// Items 1. to 8. of a numbered run; item 9 follows.
const _eight = '1. a\n2. b\n3. c\n4. d\n5. e\n6. f\n7. g\n8. h\n';

void main() {
  test('Link on an empty or blank node writes a plain wikilink', () {
    for (final body in const ['- \n', '-  \n', '- [ ] \n']) {
      final edit = runEdit(body, const Link([0], 'Lisbon stays'));
      final prefix = body.startsWith('- [ ]') ? '- [ ] ' : '- ';
      expectChanged(
        edit,
        expected: '$prefix[[Lisbon stays]]\n',
        selection: [0],
        reason: show(body),
      );
      // The link is one the parser (and the server) reads.
      expect(parseMap(edit.body).nodes.single.links, [
        'Lisbon stays',
      ], reason: show(body));
    }
  });

  test('Link does nothing on text holding a bracket', () {
    for (final body in const [
      '- see [[A]]\n',
      '- a]b\n',
      '- a[b\n',
      '- [[A|x]]\n',
    ]) {
      expectUnchanged(body, const Link([0], 'Lisbon stays'));
      expect(
        runEdit(body, const Link([0], 'Lisbon stays')).refusal,
        isNull,
        reason: show(body),
      );
    }
    // Text without a bracket still gets the alias form, and it parses.
    final edit = runEdit('- hotel\n', const Link([0], 'Lisbon stays'));
    expectChanged(edit, expected: '- [[Lisbon stays|hotel]]\n');
    expect(parseMap(edit.body).nodes.single.links, ['Lisbon stays']);
  });

  test('MoveUp MoveDown and Delete keep the tree when siblings are indented differently', () {
    // x (4 spaces) and y (2 spaces) are both children of a.
    const body = '- a\n    - x\n  - y\n';
    expect(_paths(body), [
      ['a'],
      ['a', 'x'],
      ['a', 'y'],
    ]);
    expectCases([
      (
        name: 'MoveDown of the deeper sibling',
        body: body,
        command: const MoveDown([0, 0]),
        expected: '- a\n    - y\n    - x\n',
        selection: [0, 1],
      ),
      (
        name: 'MoveUp of the shallower sibling',
        body: body,
        command: const MoveUp([0, 1]),
        expected: '- a\n    - y\n    - x\n',
        selection: [0, 0],
      ),
      (
        name: 'Delete of the deeper sibling',
        body: body,
        command: const Delete([0, 0]),
        expected: '- a\n  - y\n',
        selection: [0, 0],
      ),
    ]);
    // After MoveDown x is still a child of a, as a sibling of y.
    expect(_paths(runEdit(body, const MoveDown([0, 0])).body), [
      ['a'],
      ['a', 'y'],
      ['a', 'x'],
    ]);
  });

  test('Delete keeps the nodes after it as main branches when a numbered item has a narrower content column', () {
    // e is `1. ` (content column 3): f at 2 spaces is a main branch.
    const body = '- a\n- b\n   - c\n1. e\n  - f\n';
    expect(_paths(body), [
      ['a'],
      ['b'],
      ['b', 'c'],
      ['e'],
      ['f'],
    ]);
    final edit = runEdit(body, const Delete([2]));
    expectChanged(edit, expected: '- a\n- b\n   - c\n- f\n', selection: [1]);
    expect(_paths(edit.body), [
      ['a'],
      ['b'],
      ['b', 'c'],
      ['f'],
    ]);
  });

  test(
    'AddParent and MoveTo keep the tree when siblings are indented differently',
    () {
      expectChanged(
        runEdit('- a\n    - x\n  - y\n', const AddParent([0, 1])),
        expected: '- a\n    - x\n  - \n    - y\n',
        selection: [0, 1],
      );
      final moved = runEdit(
        '- a\n    - x\n  - y\n- b\n',
        const MoveTo([1], [0], 0),
      );
      expectChanged(
        moved,
        expected: '- a\n    - b\n    - x\n  - y\n',
        selection: [0, 0],
      );
      expect(_paths(moved.body), [
        ['a'],
        ['a', 'b'],
        ['a', 'x'],
        ['a', 'y'],
      ]);
    },
  );

  test(
    'a marker that widens from 9 to 10 takes its children and fold along',
    () {
      const body = '${_eight}9. i\n   - kid\n     - gk\n10. j\n';
      final edit = runEdit(
        body,
        const MoveDown([8]),
        view: MindMapViewState.fromJson({
          'collapsed': [
            ['i', 'kid'],
          ],
        }),
      );
      expectChanged(
        edit,
        expected: '${_eight}9. j\n10. i\n    - kid\n      - gk\n',
        selection: [9],
      );
      // kid is still i's child (not a main branch) and its fold path is kept.
      expect(_paths(edit.body).sublist(8), [
        ['j'],
        ['i'],
        ['i', 'kid'],
        ['i', 'kid', 'gk'],
      ]);
      expect(edit.viewState.collapsed, [
        ['i', 'kid'],
      ]);
    },
  );

  test(
    'a marker that widens from 9 to 10 takes its note after a blank line along',
    () {
      final edit = runEdit(
        '${_eight}9. i\n\n   note on i\n',
        const AddSiblingAbove([8]),
      );
      expectChanged(
        edit,
        expected: '${_eight}9. \n10. i\n\n    note on i\n',
        selection: [8],
      );
      final i = parseMap(edit.body).nodes.last;
      expect(i.text, 'i');
      expect(i.noteLines, ['note on i']);
      expect(parseMap(edit.body).offMap, isEmpty);
    },
  );

  test(
    'a marker that narrows from 10 to 9 takes its children and note back',
    () {
      const body =
          '${_eight}9. i\n'
          '10. j\n    - kid\n      - gk\n\n    note on j\n';
      final up = runEdit(body, const MoveUp([9]));
      expectChanged(
        up,
        expected: '${_eight}9. j\n   - kid\n     - gk\n\n   note on j\n10. i\n',
        selection: [8],
      );
      expect(_paths(up.body).sublist(8), [
        ['j'],
        ['j', 'kid'],
        ['j', 'kid', 'gk'],
        ['i'],
      ]);
      expect(parseMap(up.body).offMap, isEmpty);
      // Deleting an item above shifts every later number down, 10. to 9.
      final del = runEdit(
        '${_eight}9. i\n10. j\n    - kid\n\n    note on j\n',
        const Delete([4]),
      );
      expectChanged(
        del,
        expected:
            '1. a\n2. b\n3. c\n4. d\n5. f\n6. g\n7. h\n8. i\n'
            '9. j\n   - kid\n\n   note on j\n',
        selection: [3],
      );
    },
  );
}
