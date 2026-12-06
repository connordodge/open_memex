// WI #356 verify: pins for choices and guards the red-mode tests left open
// (invalid paths, slot arithmetic of MoveTo, Right layout, gap closing,
// renumber start, box edge cases, no-final-newline removal). Spec #349 R7,
// R12, R16, R29, R36, R46, R64, R71.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

void main() {
  test(
    'a command on a path that names no node does nothing and gives no refusal',
    () {
      const body = '- a\n  - b\n- c\n';
      for (final path in const [
        [5],
        [0, 3],
        [-1],
        [0, 0, 0],
      ]) {
        for (final command in <MindMapCommand>[
          SetText(path, 'x'),
          AddChild(path),
          AddSiblingBelow(path),
          AddSiblingAbove(path),
          AddParent(path),
          Delete(path),
          DeleteKeepChildren(path),
          MoveUp(path),
          MoveDown(path),
          Indent(path),
          Outdent(path),
          SetSide(path, MindMapSide.left),
          MoveInto(path, const [0]),
          MoveTo(path, const [0], 0),
          ToggleFold(path),
          FoldSiblings(path),
          ToggleTask(path),
          ToggleDone(path),
          Link(path, 'T'),
          TurnIntoNote(path, 'T'),
        ]) {
          final reason = '${command.runtimeType} $path';
          expectUnchanged(body, command, reason: reason);
          expect(runEdit(body, command).refusal, isNull, reason: reason);
        }
      }
      // A target or parent that names no node.
      for (final command in const <MindMapCommand>[
        MoveInto([0], [7]),
        MoveInto([0], [0, 4]),
        MoveTo([0], [7], 0),
        MoveTo([0], [0, 4], 0),
      ]) {
        expectUnchanged(body, command, reason: '${command.runtimeType}');
        expect(runEdit(body, command).refusal, isNull);
      }
      // The helpers on such a path.
      final doc = parseMap(body);
      expect(turnIntoNoteBody(doc, const [5]), '');
      final options = moveOptions(
        doc,
        const MindMapViewState().forDocument(doc),
        const [5],
        currentSide: MindMapSide.right,
      );
      for (final option in [
        options.moveUp,
        options.moveDown,
        options.indent,
        options.outdent,
        options.switchSide,
      ]) {
        expect(option.enabled, isFalse);
      }
    },
  );

  test('MoveInto the parent it is already the last child of does nothing', () {
    expectUnchanged('- p\n  - a\n  - b\n', const MoveInto([0, 1], [0]));
    expectUnchanged('- a\n- b\n', const MoveInto([1], []));
    expect(
      runEdit('- p\n  - a\n  - b\n', const MoveInto([0, 1], [0])).refusal,
      isNull,
    );
    expectCases([
      (
        name: 'a first child goes last in its own parent',
        body: '- p\n  - a\n  - b\n',
        command: const MoveInto([0, 0], [0]),
        expected: '- p\n  - b\n  - a\n',
        selection: [0, 1],
      ),
      (
        name: 'a first main branch goes last under the central node',
        body: '- a\n- b\n',
        command: const MoveInto([0], []),
        expected: '- b\n- a\n',
        selection: [1],
      ),
    ]);
  });

  test('MoveTo counts the slot among the children before the node leaves', () {
    const body = '- a\n- b\n- c\n- d\n';
    // Slots that name the node own place do nothing.
    for (final (index, slot) in const [
      (0, 0),
      (0, 1),
      (2, 2),
      (2, 3),
      (3, 3),
      (3, 4),
      (3, 9),
    ]) {
      expectUnchanged(
        body,
        MoveTo([index], const [], slot),
        reason: 'node $index slot $slot',
      );
    }
    expectCases([
      (
        name: 'first node two slots down',
        body: body,
        command: const MoveTo([0], [], 2),
        expected: '- b\n- a\n- c\n- d\n',
        selection: [1],
      ),
      (
        name: 'first node to the end slot',
        body: body,
        command: const MoveTo([0], [], 4),
        expected: '- b\n- c\n- d\n- a\n',
        selection: [3],
      ),
      (
        name: 'first node past the end',
        body: body,
        command: const MoveTo([0], [], 9),
        expected: '- b\n- c\n- d\n- a\n',
        selection: [3],
      ),
      (
        name: 'last node to the first slot',
        body: body,
        command: const MoveTo([3], [], 0),
        expected: '- d\n- a\n- b\n- c\n',
        selection: [0],
      ),
      (
        name: 'second node before the last',
        body: body,
        command: const MoveTo([1], [], 3),
        expected: '- a\n- c\n- b\n- d\n',
        selection: [2],
      ),
      (
        name: 'third node one slot up',
        body: body,
        command: const MoveTo([2], [], 1),
        expected: '- a\n- c\n- b\n- d\n',
        selection: [1],
      ),
      (
        name: 'a slot below zero is the first slot',
        body: body,
        command: const MoveTo([1], [], -5),
        expected: '- b\n- a\n- c\n- d\n',
        selection: [0],
      ),
    ]);
  });

  test('MoveTo at its own slot with a side writes only the sides entry', () {
    final edit = runEdit(
      '- a\n- b\n',
      const MoveTo([1], [], 1, side: MindMapSide.left),
    );
    expectChanged(edit, expected: '- a\n- b\n', selection: [1]);
    expect(edit.viewState.sides, {'b': MindMapSide.left});

    // The same side again changes nothing.
    final again = runEdit(
      '- a\n- b\n',
      const MoveTo([1], [], 1, side: MindMapSide.left),
      view: edit.viewState,
    );
    expect(again.changed, isFalse);
    expect(again.refusal, isNull);

    // Without a side, or for a node below a main branch, nothing happens.
    expectUnchanged('- a\n- b\n', const MoveTo([1], [], 1));
    expectUnchanged(
      '- a\n  - x\n  - y\n',
      const MoveTo([0, 1], [0], 1, side: MindMapSide.left),
    );
  });

  test('MoveTo in Right layout ignores the side', () {
    const right = MindMapViewState(layout: MindMapLayoutStyle.right);
    final moved = runEdit(
      '- a\n- b\n- c\n',
      const MoveTo([2], [], 0, side: MindMapSide.left),
      view: right,
    );
    expectChanged(moved, expected: '- c\n- a\n- b\n', selection: [0]);
    expect(moved.viewState.sides, isEmpty);
    expect(moved.viewState.layout, MindMapLayoutStyle.right);

    // At its own slot the side alone is no edit in Right layout.
    expectUnchanged(
      '- a\n- b\n',
      const MoveTo([1], [], 1, side: MindMapSide.left),
      view: right,
    );

    // A stored side is kept, not replaced.
    final kept = runEdit(
      '- a\n- b\n',
      const MoveTo([1], [], 0, side: MindMapSide.left),
      view: const MindMapViewState(
        layout: MindMapLayoutStyle.right,
        sides: {'b': MindMapSide.right},
      ),
    );
    expect(kept.viewState.sides, {'b': MindMapSide.right});
  });

  test('MoveTo with a side under another node writes no sides entry', () {
    final edit = runEdit(
      '- a\n- b\n',
      const MoveTo([1], [0], 0, side: MindMapSide.left),
    );
    expectChanged(edit, expected: '- a\n  - b\n', selection: [0, 0]);
    expect(edit.viewState.sides, isEmpty);
  });

  test('SetSide on the central node is refused and the same side again does nothing', () {
    expectUnchanged(
      '- a\n',
      const SetSide([], MindMapSide.left),
      refusal: MindMapRefusal.centralNode,
    );
    final first = runEdit('- a\n', const SetSide([0], MindMapSide.right));
    expect(first.changed, isTrue);
    expect(first.viewState.sides, {'a': MindMapSide.right});
    final second = runEdit(
      '- a\n',
      const SetSide([0], MindMapSide.right),
      view: first.viewState,
    );
    expect(second.changed, isFalse);
    expect(second.refusal, isNull);
  });

  test('TurnIntoNote on a node that holds a link does nothing and gives no refusal', () {
    for (final body in [
      '- [[Sintra]]\n',
      '- see [[Sintra]] today\n',
      '- [[Sintra|day trip]]\n  note\n',
    ]) {
      expectUnchanged(body, const TurnIntoNote([0], 'Sintra'));
      expect(
        runEdit(body, const TurnIntoNote([0], 'Sintra')).refusal,
        isNull,
        reason: body,
      );
    }
  });

  test(
    'DeleteKeepChildren with nothing above selects the first moved child',
    () {
      expectCases([
        (
          name: 'first child of the first main branch',
          body: '- a\n  - b\n  - c\n- z\n',
          command: const DeleteKeepChildren([0]),
          expected: '- b\n- c\n- z\n',
          selection: [0],
        ),
        (
          name: 'second main branch with a sibling above selects that sibling',
          body: '- a\n- b\n  - c\n',
          command: const DeleteKeepChildren([1]),
          expected: '- a\n- c\n',
          selection: [0],
        ),
        (
          name: 'nested first child with children, a sibling below',
          body: '- p\n  - a\n    - x\n    - y\n  - z\n',
          command: const DeleteKeepChildren([0, 0]),
          expected: '- p\n  - x\n  - y\n  - z\n',
          selection: [0, 0],
        ),
        (
          name: 'leaf with a sibling below selects it',
          body: '- a\n- b\n',
          command: const DeleteKeepChildren([0]),
          expected: '- b\n',
          selection: [0],
        ),
        (
          name: 'only child leaf selects the parent',
          body: '- p\n  - a\n',
          command: const DeleteKeepChildren([0, 0]),
          expected: '- p\n',
          selection: [0],
        ),
        (
          name: 'only main branch leaf selects the central node',
          body: '- a\n',
          command: const DeleteKeepChildren([0]),
          expected: '',
          selection: [],
        ),
        (
          name: 'children move above the sibling below',
          body: '- p\n  - a\n    - x\n  - z\n',
          command: const DeleteKeepChildren([0, 0]),
          expected: '- p\n  - x\n  - z\n',
          selection: [0, 0],
        ),
      ]);
    },
  );

  test(
    'a removed block after a blank line takes the blank lines that follow it',
    () {
      expectCases([
        (
          name: 'middle block between blank lines',
          body: '- a\n\n- b\n\n- c\n',
          command: const Delete([1]),
          expected: '- a\n\n- c\n',
          selection: [0],
        ),
        (
          name: 'first block of the body',
          body: '- a\n\n- b\n\n- c\n',
          command: const Delete([0]),
          expected: '- b\n\n- c\n',
          selection: [0],
        ),
        (
          name: 'block right after a line keeps the blank line after it',
          body: '- a\n- b\n\npara\n',
          command: const Delete([1]),
          expected: '- a\n\npara\n',
          selection: [0],
        ),
        (
          name: 'block between a blank line and a paragraph',
          body: '- a\n\n- b\n\npara\n',
          command: const Delete([1]),
          expected: '- a\n\npara\n',
          selection: [0],
        ),
        (
          name: 'children that take the place keep the blank lines',
          body: '- a\n\n- b\n  - x\n\n- c\n',
          command: const DeleteKeepChildren([1]),
          expected: '- a\n\n- x\n\n- c\n',
          selection: [0],
        ),
      ]);
    },
  );

  test('a run keeps the old first number after a move or an outdent', () {
    expectCases([
      (
        name: 'outdent into a run starting at 3',
        body: '3. a\n   - x\n4. b\n',
        command: const Outdent([0, 0]),
        expected: '3. a\n4. x\n5. b\n',
        selection: [1],
      ),
      (
        name: 'swap in a run starting at 3',
        body: '3. a\n4. b\n',
        command: const MoveUp([1]),
        expected: '3. b\n4. a\n',
        selection: [0],
      ),
      (
        name: 'a bullet moved in front of a run takes its first number',
        body: '5. a\n6. b\n- z\n',
        command: const MoveTo([2], [], 0),
        expected: '5. z\n6. a\n7. b\n',
        selection: [0],
      ),
      (
        name: 'a numbered child moved before the first of a run',
        body: '- a\n  5. x\n- b\n  7. y\n',
        command: const MoveTo([0, 0], [1], 0),
        expected: '- a\n- b\n  7. x\n  8. y\n',
        selection: [1, 0],
      ),
      (
        name: 'a run that is not touched keeps its numbers',
        body: '1. a\n2. b\n\npara\n\n7. c\n9. d\n',
        command: const MoveDown([0]),
        expected: '1. b\n2. a\n\npara\n\n7. c\n9. d\n',
        selection: [1],
      ),
    ]);
  });

  test(
    'ToggleTask ToggleDone and SetText handle a box with no text after it',
    () {
      expectCases([
        (
          name: 'remove a bare box',
          body: '- [ ]\n',
          command: const ToggleTask([0]),
          expected: '- \n',
          selection: [0],
        ),
        (
          name: 'remove a box with its trailing space',
          body: '- [ ] \n',
          command: const ToggleTask([0]),
          expected: '- \n',
          selection: [0],
        ),
        (
          name: 'complete a bare box',
          body: '- [ ]\n',
          command: const ToggleDone([0]),
          expected: '- [x]\n',
          selection: [0],
        ),
        (
          name: 'text after a bare box gets its space',
          body: '- [ ]\n',
          command: const SetText([0], 'z'),
          expected: '- [ ] z\n',
          selection: [0],
        ),
        (
          name: 'text after a box with a space',
          body: '- [x] \n',
          command: const SetText([0], 'z'),
          expected: '- [x] z\n',
          selection: [0],
        ),
      ]);
    },
  );

  test('Link compares the text and the title ignoring case on both sides', () {
    expectCases([
      (
        name: 'capitals in the text and in the title differ',
        body: '- LISBON stays\n',
        command: const Link([0], 'lisbon Stays'),
        expected: '- [[lisbon Stays]]\n',
        selection: [0],
      ),
      (
        name: 'capitals only in the title',
        body: '- lisbon stays\n',
        command: const Link([0], 'LISBON STAYS'),
        expected: '- [[LISBON STAYS]]\n',
        selection: [0],
      ),
      (
        name: 'a different text keeps its own case in the alias',
        body: '- Where We Sleep\n',
        command: const Link([0], 'Lisbon stays'),
        expected: '- [[Lisbon stays|Where We Sleep]]\n',
        selection: [0],
      ),
    ]);
  });

  test(
    'a numbered neighbour across another block does not set the new marker',
    () {
      expectCases([
        (
          name: 'sibling below, the next run lies behind a paragraph',
          body: '- a\n\npara\n\n5. c\n',
          command: const AddSiblingBelow([0]),
          expected: '- a\n- \n\npara\n\n5. c\n',
          selection: [1],
        ),
        (
          name: 'new parent, the run above lies behind a paragraph',
          body: '1. a\n\npara\n\n- b\n',
          command: const AddParent([1]),
          expected: '1. a\n\npara\n\n- \n  - b\n',
          selection: [1],
        ),
        (
          name: 'new parent, the run below lies behind a paragraph',
          body: '- a\n\npara\n\n5. c\n',
          command: const AddParent([0]),
          expected: '- \n  - a\n\npara\n\n5. c\n',
          selection: [0],
        ),
        (
          name: 'children kept, the run below lies behind a paragraph',
          body: '- a\n  - x\n\npara\n\n5. c\n',
          command: const DeleteKeepChildren([0]),
          expected: '- x\n\npara\n\n5. c\n',
          selection: [0],
        ),
      ]);
    },
  );

  test(
    'turnIntoNoteBody writes the title heading with LF even in a CRLF body',
    () {
      expect(
        show(
          turnIntoNoteBody(parseMap('- Day trips\r\n  - Sintra\r\n'), const [
            0,
          ]),
        ),
        show('# Day trips\n\n'),
      );
    },
  );

  test(
    'FoldSiblings and SetLayout do nothing when there is nothing to change',
    () {
      // The central node has no siblings.
      expectUnchanged('- a\n  - x\n', const FoldSiblings([]));
      // Siblings without children cannot fold.
      expectUnchanged('- a\n- b\n', const FoldSiblings([0]));
      expectUnchanged(
        '- a\n- b\n',
        const SetLayout(MindMapLayoutStyle.balanced),
      );
      expectUnchanged(
        '- a\n- b\n',
        const SetLayout(MindMapLayoutStyle.right),
        view: const MindMapViewState(layout: MindMapLayoutStyle.right),
      );
    },
  );

  test(
    'deleting the last item of a body without a final newline keeps it absent',
    () {
      expectCases([
        (
          name: 'last of two with a blank line between',
          body: '- a\n\n- b',
          command: const Delete([1]),
          expected: '- a',
          selection: [0],
        ),
        (
          name: 'the only item',
          body: '- a',
          command: const Delete([0]),
          expected: '',
          selection: [],
        ),
        (
          name: 'CRLF, last of two',
          body: '- a\r\n- b',
          command: const Delete([1]),
          expected: '- a',
          selection: [0],
        ),
      ]);
    },
  );
}
