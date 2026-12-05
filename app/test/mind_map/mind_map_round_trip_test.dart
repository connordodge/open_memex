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
}
