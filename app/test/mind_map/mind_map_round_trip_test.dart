// WI #355 (Spec #349 R13): parse then toBody() is byte-identical. Bodies are
// built in Dart strings so no editor normalises CRLF, tabs or a missing final
// newline.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';

/// name -> body.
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

/// name -> the node texts, in body order, the parser must find.
const _expectedTexts = <String, List<String>>{
  'mixed markers': ['a', 'b', 'c', 'd', 'e'],
  'numbered items': ['a', 'b', 'c', 'd', 'e'],
  'tab indents': ['a', 'b', 'c'],
  'continuation lines': ['a', 'b'],
  'tasks': ['a', 'b', 'c', 'd', '[x]e'],
  'paragraphs and headings': ['a'],
  'a table': ['x'],
  'fenced code': ['a'],
  'an unclosed fence': ['a'],
  'a leading YAML block': ['a'],
  'three separate lists': ['a', 'b', 'c'],
  'CRLF endings': ['a', 'b'],
  'mixed endings': ['a', 'b'],
  'no trailing newline': ['a', 'b'],
  'no trailing newline after CRLF lines': ['a', 'b'],
  'whitespace-only lines': ['a', 'b'],
  'trailing spaces': ['a  ', 'b\t'],
  'trailing blank lines': ['a'],
  'a Note footer': ['a'],
  'an auto-added links section': ['a'],
  'everything together': ['Book [[Lisbon stays|stays]]', '1) child'],
  'non-ASCII text': ['Pastéis de nata 🍮', 'Café'],
  'only a newline': [],
  'only a CRLF': [],
  'empty body': [],
};

void main() {
  test('parse then toBody is byte-identical for every round-trip fixture', () {
    for (final (name, body) in _fixtures) {
      final doc = MindMapDocument.parse('Lisbon trip', body);
      expect(doc.toBody(), body, reason: name);
      expect(doc.lines.join(), body, reason: name);
    }
  });

  test('round-trip fixtures hold nodes where they hold lists', () {
    // Guards the fixtures: a parser that saw nothing would round-trip too.
    for (final (name, body) in _fixtures) {
      final doc = MindMapDocument.parse('Lisbon trip', body);
      final hasList = !name.startsWith('only') && name != 'empty body';
      expect(doc.nodes.isNotEmpty, hasList, reason: name);
    }
  });

  // toBody() is the join of the split lines, so byte identity alone cannot
  // catch a parser that mis-reads the body. These two tests pin what the
  // parser found, and that the spans index real lines of the body.
  test('round-trip fixtures give the expected nodes in body order', () {
    for (final (name, body) in _fixtures) {
      final doc = MindMapDocument.parse('Lisbon trip', body);
      expect(
        [for (final n in doc.nodes) n.text],
        _expectedTexts[name],
        reason: name,
      );
    }
    expect(_expectedTexts.keys.toSet(), {for (final (n, _) in _fixtures) n});
  });

  test(
    'round-trip fixtures give spans that index the lines they came from',
    () {
      for (final (name, body) in _fixtures) {
        final doc = MindMapDocument.parse('Lisbon trip', body);
        final lines = doc.lines;
        for (final node in doc.nodes) {
          final why = '$name / ${node.text}';
          // The first line holds the marker as written, after the indent.
          expect(node.firstLine, inInclusiveRange(0, lines.length - 1));
          expect(lines[node.firstLine].trimLeft(), startsWith(node.marker));
          expect(lines[node.firstLine], contains(node.text), reason: why);
          // The subtree ends on a non-blank line of the body.
          expect(node.subtreeEnd, greaterThan(node.firstLine), reason: why);
          expect(node.subtreeEnd, lessThanOrEqualTo(lines.length), reason: why);
          expect(lines[node.subtreeEnd - 1].trim(), isNotEmpty, reason: why);
          // Continuation lines sit inside the subtree, after the first line,
          // in order, and are not blank.
          var previous = node.firstLine;
          for (final i in node.continuationLines) {
            expect(i, greaterThan(previous), reason: why);
            expect(i, lessThan(node.subtreeEnd), reason: why);
            expect(lines[i].trim(), isNotEmpty, reason: why);
            previous = i;
          }
          expect(
            node.noteLines,
            hasLength(node.continuationLines.length),
            reason: why,
          );
          // Children start inside the subtree, after the item, in order.
          var after = node.firstLine;
          for (final child in node.children) {
            expect(child.firstLine, greaterThan(after), reason: why);
            expect(child.subtreeEnd, lessThanOrEqualTo(node.subtreeEnd));
            after = child.subtreeEnd - 1;
          }
          // The map never reaches into the footer.
          final footer = lines.indexWhere(
            (l) => l.trimRight() == '<!-- memex:topics -->',
          );
          if (footer >= 0) {
            expect(node.subtreeEnd, lessThanOrEqualTo(footer), reason: why);
          }
        }
        // Items are listed in line order.
        final firsts = [for (final n in doc.nodes) n.firstLine];
        expect(firsts, [...firsts]..sort(), reason: name);
        expect(firsts.toSet(), hasLength(firsts.length), reason: name);
      }
    },
  );
}
