// WI #356: move commands (MoveUp/Down, Indent, Outdent, MoveInto, MoveTo,
// SetSide) and moveOptions (Spec #349 R12, R29, R36, R64, R71, L31).
// Table-driven: body, command, expected body, selection.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

/// P3b's map: `Time Out Market` is the last child of `Eat & drink`.
const _p3b =
    '- Where to stay\n'
    '  - [ ] Book by Friday\n'
    '- Eat & drink\n'
    '  - Pastéis de nata\n'
    '    - Manteigaria\n'
    '    - Belém\n'
    '  - Time Out Market\n';

void main() {
  test('MoveUp and MoveDown swap whole subtrees byte-exact', () {
    expectCases([
      (
        name: 'up with continuation lines and children',
        body: '- a\n- b\n  note\n  - c\n- d\n',
        command: const MoveUp([1]),
        expected: '- b\n  note\n  - c\n- a\n- d\n',
        selection: [0],
      ),
      (
        name: 'down with continuation lines and children',
        body: '- a\n- b\n  note\n  - c\n- d\n',
        command: const MoveDown([1]),
        expected: '- a\n- d\n- b\n  note\n  - c\n',
        selection: [2],
      ),
      (
        name: 'markers kept at the same depth',
        body: '* a\n+ b\n  more\n',
        command: const MoveDown([0]),
        expected: '+ b\n  more\n* a\n',
        selection: [1],
      ),
      (
        name: 'nested siblings',
        body: '- p\n  - a\n    - x\n  - b\n- q\n',
        command: const MoveUp([0, 1]),
        expected: '- p\n  - b\n  - a\n    - x\n- q\n',
        selection: [0, 0],
      ),
      (
        name: 'numbered run renumbered',
        body: '1. a\n2. b\n3. c\n',
        command: const MoveDown([0]),
        expected: '1. b\n2. a\n3. c\n',
        selection: [1],
      ),
    ]);
  });

  test(
    'MoveUp on a first sibling and MoveDown on a last sibling do nothing',
    () {
      const body = '- a\n  - x\n  - y\n- b\n';
      expectUnchanged(body, const MoveUp([0]));
      expectUnchanged(body, const MoveDown([1]));
      expectUnchanged(body, const MoveUp([0, 0]));
      expectUnchanged(body, const MoveDown([0, 1]));
      expectUnchanged(body, const MoveUp([]));
    },
  );

  test('Indent makes the node the last child of the sibling above', () {
    expectCases([
      (
        name: 'continuation lines and children re-indented',
        body: '- a\n- b\n  note\n  - c\n',
        command: const Indent([1]),
        expected: '- a\n  - b\n    note\n    - c\n',
        selection: [0, 0],
      ),
      (
        name: 'after existing children at 4 spaces',
        body: '- a\n    - x\n- b\n',
        command: const Indent([1]),
        expected: '- a\n    - x\n    - b\n',
        selection: [0, 1],
      ),
      (
        name: 'into a numbered sibling, dash marker at its content column',
        body: '1. a\n2. b\n',
        command: const Indent([1]),
        expected: '1. a\n   - b\n',
        selection: [0, 0],
      ),
      (
        name: 'numbered run renumbered after the indented item left it',
        body: '1. a\n2. b\n3. c\n',
        command: const Indent([1]),
        expected: '1. a\n   - b\n2. c\n',
        selection: [0, 0],
      ),
    ]);
    expectUnchanged(
      '- a\n  - b\n',
      const Indent([0, 0]),
      refusal: MindMapRefusal.noSiblingAbove,
    );
    expectUnchanged(
      '- a\n',
      const Indent([0]),
      refusal: MindMapRefusal.noSiblingAbove,
    );
  });

  test('Outdent makes the node the sibling right after its parent', () {
    expectCases([
      (
        name: 'later siblings stay with the parent',
        body: '- a\n  - b\n    note\n    - x\n  - c\n- d\n',
        command: const Outdent([0, 0]),
        expected: '- a\n  - c\n- b\n  note\n  - x\n- d\n',
        selection: [1],
      ),
      (
        name: 'into a numbered run',
        body: '1. a\n   - b\n2. c\n',
        command: const Outdent([0, 0]),
        expected: '1. a\n2. b\n3. c\n',
        selection: [1],
      ),
      (
        name: 'deeper level',
        body: '- a\n  - b\n    - c\n',
        command: const Outdent([0, 0, 0]),
        expected: '- a\n  - b\n  - c\n',
        selection: [0, 1],
      ),
    ]);
    expectUnchanged(
      '- a\n  - b\n',
      const Outdent([0]),
      refusal: MindMapRefusal.alreadyMainBranch,
    );
  });

  test('MoveInto makes the node the last child of the target', () {
    expectCases([
      (
        name: 'main branch into another main branch',
        body: '- a\n  - b\n- c\n  - d\n',
        command: const MoveInto([0], [1]),
        expected: '- c\n  - d\n  - a\n    - b\n',
        selection: [0, 1],
      ),
      (
        name: 'child into a leaf',
        body: '- a\n  - b\n    note\n- c\n',
        command: const MoveInto([0, 0], [1]),
        expected: '- a\n- c\n  - b\n    note\n',
        selection: [1, 0],
      ),
      (
        name: 'into the central node, a new last main branch',
        body: '- a\n  - b\n- c\n',
        command: const MoveInto([0, 0], []),
        expected: '- a\n- c\n- b\n',
        selection: [2],
      ),
    ]);
  });

  test('MoveInto its own branch is refused with ownBranch', () {
    const body = '- a\n  - b\n    - c\n- d\n';
    for (final target in const [
      [0],
      [0, 0],
      [0, 0, 0],
    ]) {
      expectUnchanged(
        body,
        MoveInto(const [0], target),
        refusal: MindMapRefusal.ownBranch,
        reason: '$target',
      );
    }
  });

  test('MoveTo between numbered siblings renumbers with the run delimiter', () {
    expectCases([
      (
        name: 'bullet among paren items',
        body: '1) x\n2) y\n- z\n',
        command: const MoveTo([2], [], 1),
        expected: '1) x\n2) z\n3) y\n',
        selection: [1],
      ),
      (
        name: 'child of another branch',
        body: '1) x\n2) y\n- p\n  - z\n',
        command: const MoveTo([2, 0], [], 1),
        expected: '1) x\n2) z\n3) y\n- p\n',
        selection: [1],
      ),
    ]);
  });

  test('MoveTo re-parents to the sibling slot', () {
    expectCases([
      (
        name: 'main branch into a slot of another node',
        body: '- a\n  - x\n  - y\n- b\n  note\n',
        command: const MoveTo([1], [0], 1),
        expected: '- a\n  - x\n  - b\n    note\n  - y\n',
        selection: [0, 1],
      ),
      (
        name: 'child to the first main branch slot',
        body: '- a\n  - b\n- c\n',
        command: const MoveTo([0, 0], [], 0),
        expected: '- b\n- a\n- c\n',
        selection: [0],
      ),
    ]);
    expectUnchanged(
      '- a\n  - b\n',
      const MoveTo([0], [0, 0], 0),
      refusal: MindMapRefusal.ownBranch,
    );
    expectUnchanged(
      '- a\n  - b\n',
      const MoveTo([0], [0], 0),
      refusal: MindMapRefusal.ownBranch,
    );
  });

  test('MoveTo with a side writes the sides entry of the main branch', () {
    final edit = runEdit(
      '- a\n- b\n- c\n',
      const MoveTo([2], [], 0, side: MindMapSide.left),
    );
    expectChanged(edit, expected: '- c\n- a\n- b\n', selection: [0]);
    expect(edit.viewState.sides, {'c': MindMapSide.left});

    // A child that becomes a main branch gets an entry only with a side.
    final withSide = runEdit(
      '- a\n  - b\n- c\n',
      const MoveTo([0, 0], [], 1, side: MindMapSide.right),
    );
    expectChanged(withSide, expected: '- a\n- b\n- c\n', selection: [1]);
    expect(withSide.viewState.sides, {'b': MindMapSide.right});
    final withoutSide = runEdit(
      '- a\n  - b\n- c\n',
      const MoveTo([0, 0], [], 1),
    );
    expect(withoutSide.viewState.sides, isEmpty);

    // A main branch moved without a side keeps its stored entry.
    final kept = runEdit(
      '- a\n- b\n',
      const MoveTo([1], [], 0),
      view: const MindMapViewState(sides: {'b': MindMapSide.left}),
    );
    expectChanged(kept, expected: '- b\n- a\n', selection: [0]);
    expect(kept.viewState.sides, {'b': MindMapSide.left});
  });

  test('SetSide writes the side and is refused in Right layout', () {
    final edit = runEdit('- a\n- b\n', const SetSide([0], MindMapSide.left));
    expectChanged(edit, expected: '- a\n- b\n', selection: [0]);
    expect(edit.viewState.sides, {'a': MindMapSide.left});
    expect(edit.viewState.layout, MindMapLayoutStyle.balanced);

    const right = MindMapViewState(
      layout: MindMapLayoutStyle.right,
      sides: {'b': MindMapSide.right},
    );
    expectUnchanged(
      '- a\n- b\n',
      const SetSide([0], MindMapSide.left),
      view: right,
      refusal: MindMapRefusal.rightLayout,
    );
    final refused = runEdit(
      '- a\n- b\n',
      const SetSide([0], MindMapSide.left),
      view: right,
    );
    expect(refused.viewState.sides, {'b': MindMapSide.right});

    expectUnchanged(
      '- a\n  - b\n',
      const SetSide([0, 0], MindMapSide.left),
      refusal: MindMapRefusal.mainBranchesOnly,
    );
  });

  test('moveOptions on the P3b map with Time Out Market selected', () {
    final doc = parseMap(_p3b);
    expect(doc.nodes.last.text, 'Time Out Market');
    final options = moveOptions(
      doc,
      const MindMapViewState().forDocument(doc),
      const [1, 1],
      currentSide: MindMapSide.left,
    );
    expect(options.moveUp.enabled, isTrue);
    expect(options.moveUp.target?.text, 'Pastéis de nata');
    expect(options.moveUp.target?.indexPath, [1, 0]);
    expect(options.moveDown.enabled, isFalse);
    expect(options.moveDown.reason, MindMapRefusal.alreadyLast);
    expect(options.indent.enabled, isTrue);
    expect(options.indent.target?.text, 'Pastéis de nata');
    expect(options.outdent.enabled, isTrue);
    expect(options.outdent.target?.text, 'Eat & drink');
    expect(options.switchSide.enabled, isFalse);
    expect(options.switchSide.reason, MindMapRefusal.mainBranchesOnly);
  });

  test('moveOptions disables Switch side in Right layout and on the ends', () {
    final doc = parseMap(_p3b);

    // A main branch: Balanced allows the switch, Right refuses it.
    final balanced = moveOptions(
      doc,
      const MindMapViewState().forDocument(doc),
      const [1],
      currentSide: MindMapSide.right,
    );
    expect(balanced.switchSide.enabled, isTrue);
    expect(balanced.switchSide.reason, isNull);
    expect(balanced.outdent.enabled, isFalse);
    expect(balanced.outdent.reason, MindMapRefusal.alreadyMainBranch);
    expect(balanced.moveUp.enabled, isTrue);
    expect(balanced.moveUp.target?.text, 'Where to stay');
    expect(balanced.moveDown.reason, MindMapRefusal.alreadyLast);
    expect(balanced.indent.target?.text, 'Where to stay');

    final right = moveOptions(
      doc,
      const MindMapViewState(layout: MindMapLayoutStyle.right).forDocument(doc),
      const [1],
      currentSide: MindMapSide.right,
    );
    expect(right.switchSide.enabled, isFalse);
    expect(right.switchSide.reason, MindMapRefusal.rightLayout);

    // A first child: nothing above, so no Move up and no Indent.
    final first = moveOptions(
      doc,
      const MindMapViewState().forDocument(doc),
      const [1, 0],
      currentSide: MindMapSide.left,
    );
    expect(first.moveUp.enabled, isFalse);
    expect(first.moveUp.reason, MindMapRefusal.alreadyFirst);
    expect(first.indent.enabled, isFalse);
    expect(first.indent.reason, MindMapRefusal.noSiblingAbove);
    expect(first.moveDown.enabled, isTrue);
    expect(first.moveDown.target?.text, 'Time Out Market');
    expect(first.outdent.target?.text, 'Eat & drink');

    // The central node: every action is disabled.
    final central = moveOptions(
      doc,
      const MindMapViewState().forDocument(doc),
      const [],
      currentSide: MindMapSide.right,
    );
    for (final option in [
      central.moveUp,
      central.moveDown,
      central.indent,
      central.outdent,
      central.switchSide,
    ]) {
      expect(option.enabled, isFalse);
      expect(option.reason, MindMapRefusal.centralNode);
    }
  });
}
