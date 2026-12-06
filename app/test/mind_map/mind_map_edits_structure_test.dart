// WI #356: structure commands (AddChild, AddSiblingBelow/Above,
// AddMainBranch, AddParent, Delete, DeleteKeepChildren) and the central-node
// refusals (Spec #349 R12, R14, R28, R29, L26). Table-driven: body, command,
// expected body, selection.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import 'mind_map_edits_helpers.dart';

void main() {
  test('AddChild writes the new child at the parent content column', () {
    expectCases([
      (
        name: 'under a bullet, 2 spaces',
        body: '- a\n',
        command: const AddChild([0]),
        expected: '- a\n  - \n',
        selection: [0, 0],
      ),
      (
        name: 'under a numbered item, 3 spaces',
        body: '1. a\n',
        command: const AddChild([0]),
        expected: '1. a\n   - \n',
        selection: [0, 0],
      ),
      (
        name: 'under a star bullet, a dash marker',
        body: '* a\n',
        command: const AddChild([0]),
        expected: '* a\n  - \n',
        selection: [0, 0],
      ),
      (
        name: 'existing children at 4 spaces',
        body: '- a\n    - b\n',
        command: const AddChild([0]),
        expected: '- a\n    - b\n    - \n',
        selection: [0, 1],
      ),
      (
        name: 'existing children indented with a tab',
        body: '- a\n\t- b\n',
        command: const AddChild([0]),
        expected: '- a\n\t- b\n\t- \n',
        selection: [0, 1],
      ),
      (
        name: 'after continuation lines and the last child subtree',
        body: '- a\n  note\n  - b\n    - c\n- d\n',
        command: const AddChild([0]),
        expected: '- a\n  note\n  - b\n    - c\n  - \n- d\n',
        selection: [0, 1],
      ),
      (
        name: 'after continuation lines of a leaf',
        body: '- a\n  note\n- d\n',
        command: const AddChild([0]),
        expected: '- a\n  note\n  - \n- d\n',
        selection: [0, 0],
      ),
      (
        name: 'deeper parent',
        body: '- a\n  - b\n',
        command: const AddChild([0, 0]),
        expected: '- a\n  - b\n    - \n',
        selection: [0, 0, 0],
      ),
      (
        name: 'on the central node, a new last main branch',
        body: '- a\n  - b\n',
        command: const AddChild([]),
        expected: '- a\n  - b\n- \n',
        selection: [1],
      ),
    ]);
  });

  test('AddSiblingBelow and AddSiblingAbove insert an empty sibling and renumber the run', () {
    expectCases([
      (
        name: 'below in a dot run',
        body: '1. a\n2. b\n',
        command: const AddSiblingBelow([0]),
        expected: '1. a\n2. \n3. b\n',
        selection: [1],
      ),
      (
        name: 'below in a paren run keeps the delimiter',
        body: '1) a\n2) b\n',
        command: const AddSiblingBelow([0]),
        expected: '1) a\n2) \n3) b\n',
        selection: [1],
      ),
      (
        name: 'below in a padded run keeps the padding',
        body: '09. a\n10. b\n',
        command: const AddSiblingBelow([0]),
        expected: '09. a\n10. \n11. b\n',
        selection: [1],
      ),
      (
        name: 'below a padded first number pads the new number',
        body: '08. a\n09. b\n',
        command: const AddSiblingBelow([0]),
        expected: '08. a\n09. \n10. b\n',
        selection: [1],
      ),
      (
        name: 'below the last item of a run continues it',
        body: '1. a\n2. b\n',
        command: const AddSiblingBelow([1]),
        expected: '1. a\n2. b\n3. \n',
        selection: [2],
      ),
      (
        name: 'run starting at 3 keeps its first number',
        body: '3. a\n4. b\n',
        command: const AddSiblingBelow([0]),
        expected: '3. a\n4. \n5. b\n',
        selection: [1],
      ),
      (
        name: 'only the touched run is renumbered',
        body: '1. a\n2. b\n\npara\n\n5. c\n6. d\n',
        command: const AddSiblingBelow([0]),
        expected: '1. a\n2. \n3. b\n\npara\n\n5. c\n6. d\n',
        selection: [1],
      ),
      (
        name: 'above in a run',
        body: '1. a\n2. b\n',
        command: const AddSiblingAbove([1]),
        expected: '1. a\n2. \n3. b\n',
        selection: [1],
      ),
      (
        name: 'below a bullet with a subtree, a dash marker',
        body: '- a\n  note\n  - c\n* b\n',
        command: const AddSiblingBelow([0]),
        expected: '- a\n  note\n  - c\n- \n* b\n',
        selection: [1],
      ),
      (
        name: 'above a main branch',
        body: '- a\n- b\n',
        command: const AddSiblingAbove([1]),
        expected: '- a\n- \n- b\n',
        selection: [1],
      ),
      (
        name: 'above a first child',
        body: '- a\n  - b\n',
        command: const AddSiblingAbove([0, 0]),
        expected: '- a\n  - \n  - b\n',
        selection: [0, 0],
      ),
      (
        name: 'below a nested numbered item',
        body: '- a\n  1. b\n     note\n  2. c\n',
        command: const AddSiblingBelow([0, 0]),
        expected: '- a\n  1. b\n     note\n  2. \n  3. c\n',
        selection: [0, 1],
      ),
    ]);
  });

  test('AddMainBranch goes after the last top-level item of the last list', () {
    expectCases([
      (
        name: 'list then paragraph',
        body: '- a\n  note\n  - b\n\nOutro\n',
        command: const AddMainBranch(),
        expected: '- a\n  note\n  - b\n- \n\nOutro\n',
        selection: [1],
      ),
      (
        name: 'continuation line after the subtree',
        body: '- a\n  - b\n\n  more\n\nOutro\n',
        command: const AddMainBranch(),
        expected: '- a\n  - b\n\n  more\n- \n\nOutro\n',
        selection: [1],
      ),
      (
        name: 'several lists, the last one',
        body: '- a\n\npara\n\n- b\n  - c\n\nEnd\n',
        command: const AddMainBranch(),
        expected: '- a\n\npara\n\n- b\n  - c\n- \n\nEnd\n',
        selection: [2],
      ),
      (
        name: 'paragraph only',
        body: 'Intro\n',
        command: const AddMainBranch(),
        expected: 'Intro\n\n- \n',
        selection: [0],
      ),
      (
        name: 'empty body',
        body: '',
        command: const AddMainBranch(),
        expected: '- \n',
        selection: [0],
      ),
      (
        name: 'above the Note footer and Auto-added links',
        body:
            '- a\n\n## Auto-added links\n\n- [[One]]\n\n'
            '<!-- memex:topics -->\n#tag\n',
        command: const AddMainBranch(),
        expected:
            '- a\n- \n\n## Auto-added links\n\n- [[One]]\n\n'
            '<!-- memex:topics -->\n#tag\n',
        selection: [1],
      ),
    ]);
  });

  test('AddMainBranch without a list starts one above the Note footer and Auto-added links', () {
    for (final body in [
      'Intro\n\n<!-- memex:topics -->\n#tag\n',
      'Intro\n\n## Auto-added links\n\n- [[One]]\n',
      'Intro\n\n## Auto-added links\n\n- [[One]]\n\n<!-- memex:topics -->\n#tag\n',
    ]) {
      final edit = runEdit(body, const AddMainBranch());
      final why = show(body);
      expect(edit.changed, isTrue, reason: why);
      expect(edit.selection, [0], reason: why);
      final lines = edit.body.split('\n');
      final item = lines.indexOf('- ');
      expect(item, greaterThan(0), reason: why);
      // Exactly one blank line between the paragraph and the new list.
      expect(lines.sublist(0, item), ['Intro', ''], reason: why);
      final footer = lines.indexOf('<!-- memex:topics -->');
      final section = lines.indexOf('## Auto-added links');
      if (footer >= 0) expect(item, lessThan(footer), reason: why);
      if (section >= 0) expect(item, lessThan(section), reason: why);
      // Everything from the section or footer on keeps its bytes.
      final tail = body.substring(
        body.indexOf(section >= 0 ? '## Auto' : '<!--'),
      );
      expect(edit.body, endsWith(tail), reason: why);
      final doc = parseMap(edit.body);
      expect([for (final n in doc.nodes) n.text], [''], reason: why);
    }
  });

  test('AddParent inserts an empty node between the node and its parent', () {
    expectCases([
      (
        name: 'nested node with a child',
        body: '- a\n  - b\n    - c\n',
        command: const AddParent([0, 0]),
        expected: '- a\n  - \n    - b\n      - c\n',
        selection: [0, 0],
      ),
      (
        name: 'main branch with continuation lines',
        body: '- a\n  note\n  - b\n- d\n',
        command: const AddParent([0]),
        expected: '- \n  - a\n    note\n    - b\n- d\n',
        selection: [0],
      ),
      (
        name: 'numbered item, the new parent takes its number',
        body: '1. a\n2. b\n',
        command: const AddParent([1]),
        expected: '1. a\n2. \n   - b\n',
        selection: [1],
      ),
    ]);
  });

  test('Delete selects the sibling above', () {
    expectCases([
      (
        name: 'removes continuation lines and descendants',
        body: '- a\n- b\n  note\n  - c\n    - e\n- d\n',
        command: const Delete([1]),
        expected: '- a\n- d\n',
        selection: [0],
      ),
      (
        name: 'last child',
        body: '- p\n  - a\n  - b\n',
        command: const Delete([0, 1]),
        expected: '- p\n  - a\n',
        selection: [0, 0],
      ),
    ]);
  });

  test('Delete selects the sibling below when there is none above', () {
    expectCases([
      (
        name: 'first child',
        body: '- a\n  - b\n    x\n  - c\n',
        command: const Delete([0, 0]),
        expected: '- a\n  - c\n',
        selection: [0, 0],
      ),
      (
        name: 'first numbered item renumbers the run',
        body: '1. a\n2. b\n3. c\n',
        command: const Delete([0]),
        expected: '1. b\n2. c\n',
        selection: [0],
      ),
    ]);
  });

  test('Delete selects the parent of an only child', () {
    expectCases([
      (
        name: 'only child, trailing paragraph kept',
        body: '- a\n  - b\n\nOutro\n',
        command: const Delete([0, 0]),
        expected: '- a\n\nOutro\n',
        selection: [0],
      ),
      (
        name: 'only main branch selects the central node',
        body: '- a\n',
        command: const Delete([0]),
        expected: '',
        selection: [],
      ),
    ]);
  });

  test('DeleteKeepChildren moves the children to its position re-indented and renumbered', () {
    expectCases([
      (
        name: 'bullet with continuation lines',
        body: '- x\n- a\n  note\n  - b\n    - c\n  - d\n- e\n',
        command: const DeleteKeepChildren([1]),
        expected: '- x\n- b\n  - c\n- d\n- e\n',
        selection: [0],
      ),
      (
        name: 'children with continuation lines',
        body: '- x\n- a\n  - b\n    note\n',
        command: const DeleteKeepChildren([1]),
        expected: '- x\n- b\n  note\n',
        selection: [0],
      ),
      (
        name: 'numbered run renumbered',
        body: '1. x\n2. a\n   1. b\n   2. c\n3. e\n',
        command: const DeleteKeepChildren([1]),
        expected: '1. x\n2. b\n3. c\n4. e\n',
        selection: [0],
      ),
      (
        name: 'leaf',
        body: '- a\n- b\n',
        command: const DeleteKeepChildren([1]),
        expected: '- a\n',
        selection: [0],
      ),
    ]);
    // R28: the empty parent AddParent made is removed, its children stay.
    expectChanged(
      runEdit(
        '- a\n  - \n    - b\n      - c\n',
        const DeleteKeepChildren([0, 0]),
      ),
      expected: '- a\n  - b\n    - c\n',
    );
  });

  test('central node refuses node commands with the body unchanged', () {
    const body = '# Plan\n\n- a\n  - b\n';
    for (final command in const <MindMapCommand>[
      AddSiblingBelow([]),
      AddSiblingAbove([]),
      AddParent([]),
      Delete([]),
      DeleteKeepChildren([]),
      ToggleTask([]),
      ToggleDone([]),
      Link([], 'Lisbon trip'),
      TurnIntoNote([], 'Lisbon trip'),
      SetText([], 'Porto trip'),
    ]) {
      expectUnchanged(
        body,
        command,
        refusal: command is ToggleDone ? null : MindMapRefusal.centralNode,
        reason: command.runtimeType.toString(),
      );
    }
  });
}
