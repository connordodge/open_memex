// WI #356: properties over every command (Spec #349 R9, R13, R17; ruling
// D4). Every command on every node of A1's round-trip fixtures leaves
// paragraphs, headings, tables, fenced code, the YAML block, the Note footer
// and the Auto-added links section byte-identical and in order, keeps line
// endings, and returns `forDocument` of the new body. Seeded chains (fixed
// seeds) check the same after several edits in a row.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_edits_helpers.dart';

/// A1's round-trip fixtures (mind_map_round_trip_test.dart), name -> body.
const _fixtures = <(String, String)>[
  ('mixed markers', '- a\n* b\n+ c\n  - d\n    * e\n'),
  ('numbered items', '1. a\n2) b\n09. c\n   - d\n10) e\n'),
  ('tab indents', '- a\n\t- b\n\t\t- c\n\t  text\n'),
  ('continuation lines', '- a\n  note\n\n  more\nlazy\n- b\n    deep\n'),
  ('tasks', '- [ ] a\n- [x] b\n- [X] c\n* [ ] d\n  - [x]e\n'),
  (
    'paragraphs and headings',
    '# Title\n\nIntro text\nmore\n\n- a\n\n## Two\n\nOutro\n',
  ),
  ('a table', '| a | b |\n|---|---|\n| 1 | 2 |\n\n- x\n'),
  ('fenced code', '```dart\n- not a node\n```\n- a\n'),
  ('an unclosed fence', '- a\n```\n- b\n'),
  ('a leading YAML block', '---\nkind: trip\n---\n- a\n'),
  ('three separate lists', '- a\n\npara\n\n* b\n\n## H\n1) c\n'),
  ('CRLF endings', '- a\r\n  - b\r\n  note\r\n\r\ntext\r\n'),
  ('mixed endings', '- a\r\n- b\n  note\r\n\n'),
  ('no trailing newline', '- a\n- b'),
  ('no trailing newline after CRLF lines', '- a\r\n- b'),
  ('whitespace-only lines', '- a\n   \n\t\n- b\n'),
  ('trailing spaces', '- a  \n  - b\t\n'),
  ('trailing blank lines', '- a\n\n\n'),
  (
    'a Note footer',
    '- a\n\n<!-- memex:topics -->\n[[Topic~about]]\n#tag\n\nstray\n',
  ),
  (
    'an auto-added links section',
    '- a\n\n## Auto-added links\n\n- [[One]]\n- [[Two]]\n',
  ),
  (
    'everything together',
    '---\r\nkind: trip\r\n---\r\n# Plan\n\n- [ ] Book [[Lisbon stays|stays]]\n'
        '\tnote\r\n\t- 1) child\n\n| a |\n|---|\n\n```\n- x\n```\n'
        '\n## Auto-added links\n\n- [[One]]\n\n<!-- memex:topics -->\n#tag',
  ),
  ('non-ASCII text', '- Pastéis de nata 🍮\n  - Café\n'),
  ('only a newline', '\n'),
  ('only a CRLF', '\r\n'),
  ('empty body', ''),
];

/// The non-blank lines of [doc] that belong to no node (neither an item's
/// first line nor a continuation line), with their terminators, in order.
List<String> _offMapLines(MindMapDocument doc) {
  final owned = <int>{
    for (final node in doc.nodes) ...[
      node.firstLine,
      ...node.continuationLines,
    ],
  };
  return [
    for (final (i, line) in doc.lines.indexed)
      if (!owned.contains(i) && line.trim().isNotEmpty) line,
  ];
}

/// Every command on [path] of [doc], and the commands with no path.
List<MindMapCommand> _commandsOn(MindMapDocument doc, List<int> path) => [
  SetText(path, 'edited'),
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
  MoveTo(path, const [], 0),
  MoveTo(path, const [], 0, side: MindMapSide.right),
  for (final target in [const <int>[], ...doc.nodes.map((n) => n.indexPath)])
    MoveInto(path, target),
  ToggleFold(path),
  FoldSiblings(path),
  ToggleTask(path),
  ToggleDone(path),
  Link(path, 'Lisbon stays'),
  TurnIntoNote(path, 'Lisbon stays'),
];

const _pathless = <MindMapCommand>[
  AddMainBranch(),
  SetLayout(MindMapLayoutStyle.right),
];

List<List<int>> _paths(MindMapDocument doc) => [
  const [],
  for (final node in doc.nodes) node.indexPath,
];

/// A view state that folds and sides every node of [doc].
MindMapViewState _everything(MindMapDocument doc) => MindMapViewState(
  collapsed: [
    for (final p in _paths(doc)) p.isEmpty ? const [] : _textPath(doc, p),
  ],
  sides: {for (final n in doc.mainBranches) n.text: MindMapSide.left},
).forDocument(doc);

List<String> _textPath(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    node = node.children[i];
  }
  return node.textPath;
}

/// Checks the R9, R13 and R17 properties of [edit] made on [before].
void _checkProperties(
  String name,
  MindMapDocument before,
  MindMapViewState view,
  MindMapCommand command,
  MindMapEdit edit,
) {
  final why = '$name / ${command.runtimeType} / ${show(before.toBody())}';
  final body = before.toBody();
  if (!edit.changed) {
    expect(edit.body, body, reason: why);
    expect(edit.viewState.toJson(), view.toJson(), reason: why);
    return;
  }
  final after = parseMap(edit.body);
  expect(_offMapLines(after), _offMapLines(before), reason: why);
  expect(
    edit.viewState.toJson(),
    edit.viewState.forDocument(after).toJson(),
    reason: why,
  );
  if (body.isNotEmpty && !body.endsWith('\n') && edit.body.isNotEmpty) {
    expect(edit.body, isNot(endsWith('\n')), reason: why);
  }
}

void main() {
  test('every command on every node keeps non-list content byte-identical and in order', () {
    var changed = 0;
    for (final (name, body) in _fixtures) {
      final doc = parseMap(body);
      for (final view in [
        const MindMapViewState().forDocument(doc),
        _everything(doc),
      ]) {
        for (final path in _paths(doc)) {
          for (final command in [..._commandsOn(doc, path), ..._pathless]) {
            final edit = applyMindMapCommand(doc, view, command);
            if (edit.changed) changed++;
            _checkProperties(name, doc, view, command, edit);
          }
        }
      }
    }
    // Guards the property: most commands change something.
    expect(changed, greaterThan(1000));
  });

  test('seeded command chains keep non-list content byte-identical', () {
    for (final seed in const [1, 7, 42, 356, 2026]) {
      final random = Random(seed);
      for (final (name, body) in _fixtures) {
        final offMap = _offMapLines(parseMap(body));
        var current = body;
        var view = const MindMapViewState();
        for (var step = 0; step < 6; step++) {
          final doc = parseMap(current);
          view = view.forDocument(doc);
          final paths = _paths(doc);
          final path = paths[random.nextInt(paths.length)];
          final commands = [..._commandsOn(doc, path), ..._pathless];
          final command = commands[random.nextInt(commands.length)];
          final edit = applyMindMapCommand(doc, view, command);
          _checkProperties(
            '$name seed $seed step $step',
            doc,
            view,
            command,
            edit,
          );
          current = edit.body;
          view = edit.viewState;
        }
        expect(
          _offMapLines(parseMap(current)),
          offMap,
          reason: '$name seed $seed',
        );
      }
    }
  });

  test('a CRLF body gets CRLF on every written line and no final newline stays absent', () {
    expectCases([
      (
        name: 'CRLF AddChild',
        body: '- a\r\n  - b\r\n',
        command: const AddChild([0]),
        expected: '- a\r\n  - b\r\n  - \r\n',
        selection: [0, 1],
      ),
      (
        name: 'CRLF AddSiblingAbove',
        body: '- a\r\n- b\r\n',
        command: const AddSiblingAbove([1]),
        expected: '- a\r\n- \r\n- b\r\n',
        selection: [1],
      ),
      (
        name: 'CRLF AddMainBranch without a list',
        body: 'Intro\r\n',
        command: const AddMainBranch(),
        expected: 'Intro\r\n\r\n- \r\n',
        selection: [0],
      ),
      (
        name: 'CRLF Indent',
        body: '- a\r\n- b\r\n  note\r\n',
        command: const Indent([1]),
        expected: '- a\r\n  - b\r\n    note\r\n',
        selection: [0, 0],
      ),
      (
        name: 'CRLF AddParent',
        body: '- a\r\n',
        command: const AddParent([0]),
        expected: '- \r\n  - a\r\n',
        selection: [0],
      ),
      (
        name: 'CRLF numbered sibling',
        body: '1. a\r\n2. b\r\n',
        command: const AddSiblingBelow([0]),
        expected: '1. a\r\n2. \r\n3. b\r\n',
        selection: [1],
      ),
      (
        name: 'no final newline AddSiblingBelow',
        body: '- a\n- b',
        command: const AddSiblingBelow([1]),
        expected: '- a\n- b\n- ',
        selection: [2],
      ),
      (
        name: 'no final newline AddChild',
        body: '- a\n- b',
        command: const AddChild([1]),
        expected: '- a\n- b\n  - ',
        selection: [1, 0],
      ),
      (
        name: 'no final newline AddMainBranch',
        body: '- a\n- b',
        command: const AddMainBranch(),
        expected: '- a\n- b\n- ',
        selection: [2],
      ),
      (
        name: 'no final newline AddMainBranch without a list',
        body: 'Intro',
        command: const AddMainBranch(),
        expected: 'Intro\n\n- ',
        selection: [0],
      ),
      (
        name: 'no final newline Delete of the last item',
        body: '- a\n- b',
        command: const Delete([1]),
        expected: '- a',
        selection: [0],
      ),
      (
        name: 'no final newline MoveUp of the last item',
        body: '- a\n- b',
        command: const MoveUp([1]),
        expected: '- b\n- a',
        selection: [0],
      ),
      (
        name: 'no final newline MoveDown onto the last line',
        body: '- a\n  note\n- b',
        command: const MoveDown([0]),
        expected: '- b\n- a\n  note',
        selection: [1],
      ),
      (
        name: 'no final newline Outdent',
        body: '- a\n  - b',
        command: const Outdent([0, 0]),
        expected: '- a\n- b',
        selection: [1],
      ),
      (
        name: 'CRLF with no final newline',
        body: '- a\r\n- b',
        command: const AddSiblingBelow([1]),
        expected: '- a\r\n- b\r\n- ',
        selection: [2],
      ),
    ]);

    // Every command on every node of CRLF bodies: every line ends CRLF.
    for (final body in const [
      '- a\r\n  - b\r\n  note\r\n\r\ntext\r\n',
      '# Plan\r\n\r\n1. a\r\n   - b\r\n2. c\r\n',
    ]) {
      final doc = parseMap(body);
      final view = const MindMapViewState().forDocument(doc);
      for (final path in _paths(doc)) {
        for (final command in [..._commandsOn(doc, path), ..._pathless]) {
          final edit = applyMindMapCommand(doc, view, command);
          for (final line in parseMap(edit.body).lines) {
            expect(
              line,
              endsWith('\r\n'),
              reason: '${command.runtimeType} on $path: ${show(edit.body)}',
            );
          }
        }
      }
    }
  });
}
