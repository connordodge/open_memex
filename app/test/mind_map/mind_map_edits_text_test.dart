// WI #356: node text commands (SetText, ToggleTask, ToggleDone, Link,
// TurnIntoNote) and turnIntoNoteBody (Spec #349 R7, R9, R44, R46, R47).
// Table-driven: body, command, expected body, selection.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

void main() {
  test('SetText replaces the first-line text and keeps marker box and continuation bytes', () {
    expectCases([
      (
        name: 'task item with continuation lines',
        body: '# Plan\n\n- [ ] Book by Friday\n  call first\n  - Ask Ana\n- Other\n\nOutro\n',
        command: const SetText([0], 'Book by Sunday'),
        expected: '# Plan\n\n- [ ] Book by Sunday\n  call first\n  - Ask Ana\n- Other\n\nOutro\n',
        selection: [0],
      ),
      (
        name: 'done task',
        body: '- [x] a\n- b\n',
        command: const SetText([0], 'c'),
        expected: '- [x] c\n- b\n',
        selection: [0],
      ),
      (
        name: 'numbered marker kept',
        body: '1. old\n2. b\n',
        command: const SetText([0], 'new'),
        expected: '1. new\n2. b\n',
        selection: [0],
      ),
      (
        name: 'paren marker and star bullets kept',
        body: '* a\n  3) old\n',
        command: const SetText([0, 0], 'new'),
        expected: '* a\n  3) new\n',
        selection: [0, 0],
      ),
      (
        name: 'extra spaces after the marker kept',
        body: '-   a\n',
        command: const SetText([0], 'z'),
        expected: '-   z\n',
        selection: [0],
      ),
      (
        name: 'tab-indented child',
        body: '- a\n\t- b\n\t  note\n',
        command: const SetText([0, 0], 'c'),
        expected: '- a\n\t- c\n\t  note\n',
        selection: [0, 0],
      ),
      (
        name: 'empty node gets text',
        body: '- a\n- \n',
        command: const SetText([1], 'b'),
        expected: '- a\n- b\n',
        selection: [1],
      ),
      (
        name: 'node edited to empty stays a node',
        body: '- a\n- b\n',
        command: const SetText([1], ''),
        expected: '- a\n- \n',
        selection: [1],
      ),
      (
        name: 'CRLF body',
        body: '- a\r\n- b\r\n',
        command: const SetText([0], 'z'),
        expected: '- z\r\n- b\r\n',
        selection: [0],
      ),
      (
        name: 'no final newline',
        body: '- a\n- b',
        command: const SetText([1], 'c'),
        expected: '- a\n- c',
        selection: [1],
      ),
    ]);
  });

  test('SetText writes each newline in the text as one space', () {
    expectCases([
      (
        name: 'LF and CRLF',
        body: '- x\n',
        command: const SetText([0], 'a\nb\r\nc'),
        expected: '- a b c\n',
        selection: [0],
      ),
      (
        name: 'lone CR',
        body: '- x\n',
        command: const SetText([0], 'a\rb'),
        expected: '- a b\n',
        selection: [0],
      ),
      (
        name: 'two LFs give two spaces',
        body: '- x\n- y\n',
        command: const SetText([1], 'a\n\nb'),
        expected: '- x\n- a  b\n',
        selection: [1],
      ),
    ]);
  });

  test(
    'ToggleTask adds a box after the marker and removes an existing one',
    () {
      expectCases([
        (
          name: 'bullet',
          body: '- a\n',
          command: const ToggleTask([0]),
          expected: '- [ ] a\n',
          selection: [0],
        ),
        (
          name: 'numbered',
          body: '1. a\n',
          command: const ToggleTask([0]),
          expected: '1. [ ] a\n',
          selection: [0],
        ),
        (
          name: 'nested with continuation lines',
          body: '- p\n  - a\n    note\n',
          command: const ToggleTask([0, 0]),
          expected: '- p\n  - [ ] a\n    note\n',
          selection: [0, 0],
        ),
        (
          name: 'remove open box',
          body: '- [ ] a\n- b\n',
          command: const ToggleTask([0]),
          expected: '- a\n- b\n',
          selection: [0],
        ),
        (
          name: 'remove done box',
          body: '- [x] a\n',
          command: const ToggleTask([0]),
          expected: '- a\n',
          selection: [0],
        ),
        (
          name: 'remove capital done box after paren marker',
          body: '1) [X] a\n',
          command: const ToggleTask([0]),
          expected: '1) a\n',
          selection: [0],
        ),
        (
          name: 'empty node',
          body: '- \n',
          command: const ToggleTask([0]),
          expected: '- [ ] \n',
          selection: [0],
        ),
      ]);
    },
  );

  test('ToggleDone flips the box and does nothing without one', () {
    expectCases([
      (
        name: 'open to done',
        body: '- [ ] a\n',
        command: const ToggleDone([0]),
        expected: '- [x] a\n',
        selection: [0],
      ),
      (
        name: 'done to open',
        body: '- [x] a\n',
        command: const ToggleDone([0]),
        expected: '- [ ] a\n',
        selection: [0],
      ),
      (
        name: 'capital done to open',
        body: '- [X] a\n',
        command: const ToggleDone([0]),
        expected: '- [ ] a\n',
        selection: [0],
      ),
      (
        name: 'numbered open to done',
        body: '- p\n  1. [ ] a\n',
        command: const ToggleDone([0, 0]),
        expected: '- p\n  1. [x] a\n',
        selection: [0, 0],
      ),
    ]);
    expectUnchanged('- a\n- [ ] b\n', const ToggleDone([0]));
    // `[x]a` (no space) is text, not a box (A1).
    expectUnchanged('- [x]a\n', const ToggleDone([0]));
  });

  test('ToggleTask and ToggleDone keep the fold path of the node', () {
    const view = MindMapViewState(
      collapsed: [
        ['a'],
      ],
    );
    for (final command in const [
      ToggleTask([0]),
      ToggleDone([0]),
    ]) {
      final body = command is ToggleTask ? '- a\n  - b\n' : '- [ ] a\n  - b\n';
      final edit = runEdit(body, command, view: view);
      expect(edit.changed, isTrue);
      expect(edit.viewState.collapsed, [
        ['a'],
      ]);
    }
  });

  test(
    'Link writes a plain wikilink when the text equals the title ignoring case',
    () {
      expectCases([
        (
          name: 'lower case',
          body: '- lisbon stays\n',
          command: const Link([0], 'Lisbon stays'),
          expected: '- [[Lisbon stays]]\n',
          selection: [0],
        ),
        (
          name: 'same case',
          body: '- Lisbon stays\n  - x\n',
          command: const Link([0], 'Lisbon stays'),
          expected: '- [[Lisbon stays]]\n  - x\n',
          selection: [0],
        ),
        (
          name: 'aliased',
          body: '- where we sleep\n',
          command: const Link([0], 'Lisbon stays'),
          expected: '- [[Lisbon stays|where we sleep]]\n',
          selection: [0],
        ),
        (
          name: 'task box and continuation kept',
          body: '- a\n  - [ ] where we sleep\n    note\n',
          command: const Link([0, 0], 'Lisbon stays'),
          expected: '- a\n  - [ ] [[Lisbon stays|where we sleep]]\n    note\n',
          selection: [0, 0],
        ),
      ]);
    },
  );

  test('TurnIntoNote makes the node a wikilink and keeps children and continuation lines', () {
    expectCases([
      (
        name: 'with note and child',
        body: '- Day trips\n  take the train\n  - Sintra\n- Food\n',
        command: const TurnIntoNote([0], 'Day trips'),
        expected: '- [[Day trips]]\n  take the train\n  - Sintra\n- Food\n',
        selection: [0],
      ),
      (
        name: 'numbered task',
        body: '1. [ ] Day trips\n',
        command: const TurnIntoNote([0], 'Day trips'),
        expected: '1. [ ] [[Day trips]]\n',
        selection: [0],
      ),
    ]);
    expectUnchanged(
      '- see [[Sintra]]\n',
      const TurnIntoNote([0], 'see Sintra'),
    );
    expectUnchanged(
      '- [[Sintra|day trip]]\n',
      const TurnIntoNote([0], 'day trip'),
    );
  });

  test('turnIntoNoteBody gives the continuation lines without indent or a title heading', () {
    for (final (name, body, path, expected)
        in <(String, String, List<int>, String)>[
          (
            'one line',
            '- Day trips\n  take the train\n  - Sintra\n',
            [0],
            'take the train',
          ),
          (
            'blank line kept between lines',
            '- Day trips\n  take the train\n\n  pack water\n- Food\n',
            [0],
            'take the train\n\npack water',
          ),
          (
            'nested node, deeper indent removed only to the content column',
            '- a\n  - Day trips\n    take the train\n      indented more\n',
            [0, 0],
            'take the train\n  indented more',
          ),
          (
            'CRLF body joins with CRLF',
            '- Day trips\r\n  take the train\r\n  pack water\r\n',
            [0],
            'take the train\r\npack water',
          ),
          (
            'numbered item content column',
            '1. Day trips\n   take the train\n',
            [0],
            'take the train',
          ),
          (
            'no continuation lines',
            '- Day trips\n  - Sintra\n',
            [0],
            '# Day trips\n\n',
          ),
          ('leaf', '- a\n  - Sintra\n', [0, 0], '# Sintra\n\n'),
        ]) {
      expect(
        show(turnIntoNoteBody(parseMap(body), path)),
        show(expected),
        reason: name,
      );
    }
  });
}
