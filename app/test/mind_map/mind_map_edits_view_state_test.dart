// WI #356: view-state commands (ToggleFold, FoldSiblings, SetLayout), the
// TD3 path rewrite that makes folds and sides follow a node, and pruning to
// forDocument (Spec #349 R16, R17, R29, R36, TD3; ruling D4).

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

void main() {
  test('ToggleFold adds and removes the node path and leaves the body byte-identical', () {
    const body = '# Plan\r\n\r\n- a\r\n  - b\r\n    - c\r\n- d';

    // A leaf does nothing.
    expectUnchanged(body, const ToggleFold([1]));
    expectUnchanged(body, const ToggleFold([0, 0, 0]));

    // A main branch.
    final fold = runEdit(body, const ToggleFold([0]));
    expect(fold.changed, isTrue);
    expect(fold.body, body);
    expect(fold.selection, [0]);
    expect(fold.viewState.collapsed, [
      ['a'],
    ]);
    final unfold = runEdit(body, const ToggleFold([0]), view: fold.viewState);
    expect(unfold.changed, isTrue);
    expect(unfold.body, body);
    expect(unfold.viewState.collapsed, isEmpty);

    // A nested node, next to a fold already stored.
    final nested = runEdit(
      body,
      const ToggleFold([0, 0]),
      view: fold.viewState,
    );
    expect(nested.body, body);
    expect(nested.selection, [0, 0]);
    expect(nested.viewState.collapsed, [
      ['a'],
      ['a', 'b'],
    ]);
    final nestedOff = runEdit(
      body,
      const ToggleFold([0, 0]),
      view: nested.viewState,
    );
    expect(nestedOff.viewState.collapsed, [
      ['a'],
    ]);

    // The central node toggles `[]`.
    final central = runEdit(body, const ToggleFold([]));
    expect(central.changed, isTrue);
    expect(central.body, body);
    expect(central.selection, isEmpty);
    expect(central.viewState.collapsed, [<String>[]]);
    final centralOff = runEdit(
      body,
      const ToggleFold([]),
      view: central.viewState,
    );
    expect(centralOff.body, body);
    expect(centralOff.viewState.collapsed, isEmpty);
  });

  test(
    'FoldSiblings folds every sibling with children and then unfolds them all',
    () {
      const body = '- a\n  - x\n- b\n  - y\n- c\n';
      const one = MindMapViewState(
        collapsed: [
          ['a'],
        ],
      );

      // One sibling unfolded: fold every sibling that has children. The leaf
      // `c` is selected and stays unfolded.
      final fold = runEdit(body, const FoldSiblings([2]), view: one);
      expect(fold.changed, isTrue);
      expect(fold.body, body);
      expect(fold.selection, [2]);
      expect(fold.viewState.collapsed, [
        ['a'],
        ['b'],
      ]);

      // All folded: unfold them all.
      final unfold = runEdit(
        body,
        const FoldSiblings([0]),
        view: fold.viewState,
      );
      expect(unfold.changed, isTrue);
      expect(unfold.body, body);
      expect(unfold.viewState.collapsed, isEmpty);

      // None folded: fold them all.
      final none = runEdit(body, const FoldSiblings([1]));
      expect(none.viewState.collapsed, [
        ['a'],
        ['b'],
      ]);
    },
  );

  test('FoldSiblings acts on one level only', () {
    const body = '- p\n  - a\n    - x\n  - b\n    - y\n  - c\n- q\n  - z\n';
    final fold = runEdit(body, const FoldSiblings([0, 0]));
    expect(fold.body, body);
    expect(fold.viewState.collapsed, [
      ['p', 'a'],
      ['p', 'b'],
    ]);

    // The central node and folds on other levels are kept.
    final kept = runEdit(
      body,
      const FoldSiblings([0, 1]),
      view: const MindMapViewState(
        collapsed: [
          [],
          ['q'],
          ['p', 'a'],
          ['p', 'b'],
        ],
      ),
    );
    expect(kept.viewState.collapsed, [
      <String>[],
      ['q'],
    ]);
  });

  test('SetLayout writes the layout and keeps stored sides', () {
    const body = '- a\n- b\n';
    final edit = runEdit(
      body,
      const SetLayout(MindMapLayoutStyle.right),
      view: const MindMapViewState(sides: {'a': MindMapSide.left}),
    );
    expect(edit.changed, isTrue);
    expect(edit.body, body);
    expect(edit.viewState.layout, MindMapLayoutStyle.right);
    expect(edit.viewState.sides, {'a': MindMapSide.left});

    final back = runEdit(
      body,
      const SetLayout(MindMapLayoutStyle.balanced),
      view: edit.viewState,
    );
    expect(back.viewState.layout, MindMapLayoutStyle.balanced);
    expect(back.viewState.sides, {'a': MindMapSide.left});
  });

  test('renaming moves and deleting rewrite fold paths and sides', () {
    const tree = '- a\n  - b\n    - c\n      - e\n- d\n  - f\n';
    const folded = MindMapViewState(
      collapsed: [
        ['a'],
        ['a', 'b'],
        ['d'],
      ],
      sides: {'a': MindMapSide.left, 'd': MindMapSide.right},
    );

    for (final (name, command, collapsed, sides)
        in <
          (String, MindMapCommand, List<List<String>>, Map<String, MindMapSide>)
        >[
          (
            'SetText renames the node and its descendants',
            const SetText([0], 'z'),
            [
              ['z'],
              ['z', 'b'],
              ['d'],
            ],
            {'z': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'SetText on a nested node',
            const SetText([0, 0], 'y'),
            [
              ['a'],
              ['a', 'y'],
              ['d'],
            ],
            {'a': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'Link renames',
            const Link([0], 'Lisbon stays'),
            [
              ['[[Lisbon stays|a]]'],
              ['[[Lisbon stays|a]]', 'b'],
              ['d'],
            ],
            {'[[Lisbon stays|a]]': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'TurnIntoNote renames',
            const TurnIntoNote([0], 'a'),
            [
              ['[[a]]'],
              ['[[a]]', 'b'],
              ['d'],
            ],
            {'[[a]]': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'Delete drops the subtree entries',
            const Delete([0]),
            [
              ['d'],
            ],
            {'d': MindMapSide.right},
          ),
          (
            'Delete of a nested node drops its entries only',
            const Delete([0, 0]),
            [
              ['a'],
              ['d'],
            ],
            {'a': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'MoveInto re-roots the moved subtree',
            const MoveInto([0, 0], [1]),
            [
              ['a'],
              ['d'],
              ['d', 'b'],
            ],
            {'a': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'Indent of a main branch re-roots it and drops its side',
            const Indent([1]),
            [
              ['a'],
              ['a', 'b'],
              ['a', 'd'],
            ],
            {'a': MindMapSide.left},
          ),
          (
            'Outdent to a main branch re-roots without a side',
            const Outdent([0, 0]),
            [
              ['a'],
              ['b'],
              ['d'],
            ],
            {'a': MindMapSide.left, 'd': MindMapSide.right},
          ),
          (
            'AddParent re-roots under the empty new node',
            const AddParent([0]),
            [
              ['', 'a'],
              ['', 'a', 'b'],
              ['d'],
            ],
            {'d': MindMapSide.right},
          ),
          (
            'DeleteKeepChildren re-roots the children',
            const DeleteKeepChildren([0]),
            [
              ['b'],
              ['d'],
            ],
            {'d': MindMapSide.right},
          ),
          (
            'MoveDown keeps paths in body order',
            const MoveDown([0]),
            [
              ['d'],
              ['a'],
              ['a', 'b'],
            ],
            {'d': MindMapSide.right, 'a': MindMapSide.left},
          ),
          (
            'MoveTo re-roots',
            const MoveTo([0, 0], [1], 0),
            [
              ['a'],
              ['d'],
              ['d', 'b'],
            ],
            {'a': MindMapSide.left, 'd': MindMapSide.right},
          ),
        ]) {
      final edit = runEdit(tree, command, view: folded);
      expect(edit.changed, isTrue, reason: name);
      expect(edit.viewState.collapsed, collapsed, reason: name);
      expect(edit.viewState.sides, sides, reason: name);
      // toJson keeps the same order (D4).
      expect(
        (edit.viewState.toJson()['sides'] as Map?)?.keys.toList() ??
            const <String>[],
        sides.keys.toList(),
        reason: name,
      );
    }
  });

  test(
    'every result view state drops entries matching no node in body order',
    () {
      const body = '- a\n  - x\n- b\n  - y\n- c\n';
      // Raw state, never resolved: a stale fold, a stale side, out of order.
      const stale = MindMapViewState(
        collapsed: [
          ['ghost'],
          ['b'],
          ['a'],
          ['c', 'gone'],
        ],
        sides: {
          'ghost': MindMapSide.left,
          'b': MindMapSide.left,
          'a': MindMapSide.right,
        },
      );
      for (final command in const <MindMapCommand>[
        SetText([2], 'c2'),
        AddChild([2]),
        AddMainBranch(),
        ToggleTask([2]),
        ToggleFold([]),
        SetLayout(MindMapLayoutStyle.right),
        MoveUp([2]),
      ]) {
        final edit = runEdit(body, command, view: stale, raw: true);
        final why = command.runtimeType.toString();
        expect(edit.changed, isTrue, reason: why);
        final collapsed = edit.viewState.collapsed;
        expect(collapsed, isNot(contains(['ghost'])), reason: why);
        expect(collapsed, isNot(contains(['c', 'gone'])), reason: why);
        expect(
          edit.viewState.sides.keys,
          isNot(contains('ghost')),
          reason: why,
        );
        final json = edit.viewState.toJson();
        expect(json, resolvedJson(edit.body, edit.viewState), reason: why);
        // Body order: `a` before `b`, in folds and in sides.
        final folds = [
          for (final path in json['collapsed']! as List)
            (path as List).join('/'),
        ];
        expect(folds.indexOf('a'), lessThan(folds.indexOf('b')), reason: why);
        expect((json['sides']! as Map).keys.toList(), ['a', 'b'], reason: why);
      }
    },
  );
}
