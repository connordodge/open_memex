// WI #355 (Spec #349 R2-R13, R17, TD3, D1, D14): MindMapDocument parse,
// spans, paths and off-map data. Pure Dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';

MindMapDocument _parse(String body, {String title = 'Lisbon trip'}) =>
    MindMapDocument.parse(title, body);

List<String> _texts(List<MindMapNode> nodes) => [for (final n in nodes) n.text];

/// The main-branch texts of [body].
List<String> _main(String body) => _texts(_parse(body).mainBranches);

/// Every list-item node text of [body], in body order.
List<String> _all(String body) => _texts(_parse(body).nodes);

void main() {
  test('mindMapRole is the mind-map role spelling', () {
    expect(mindMapRole, 'mind-map');
  });

  group('central node (R2)', () {
    test(
      'the title is the central node with the main branches as children',
      () {
        // Built from run-time values, not const.
        final title = ['Lisbon', 'trip'].join(' ');
        final doc = MindMapDocument.parse(title, '- Getting there\n- Food\n');
        expect(doc.title, title);
        expect(doc.central.text, title);
        expect(_texts(doc.central.children), ['Getting there', 'Food']);
        expect(_texts(doc.mainBranches), ['Getting there', 'Food']);
      },
    );
  });

  group('main branches (R3)', () {
    test(
      'three separate lists give main branches from all three in body order',
      () {
        const body =
            '- one\n'
            '- two\n'
            '\n'
            'Some words between.\n'
            '\n'
            '* three\n'
            '\n'
            '## Later\n'
            '1. four\n'
            '2. five\n';
        expect(_main(body), ['one', 'two', 'three', 'four', 'five']);
      },
    );

    test('a top-level item indented by two spaces is still a main branch', () {
      expect(_main('  - a\n- b\n'), ['a', 'b']);
    });
  });

  group('markers (R5)', () {
    test('each of the five markers makes a node with text a', () {
      for (final body in ['- a', '* a', '+ a', '1. a', '1) a']) {
        final doc = _parse(body);
        expect(_texts(doc.mainBranches), ['a'], reason: body);
        expect(doc.nodes, hasLength(1), reason: body);
      }
    });

    test('the marker is kept as written', () {
      final doc = _parse('- a\n* b\n+ c\n09. d\n3) e\n10. f\n');
      expect(
        [for (final n in doc.nodes) n.marker],
        ['-', '*', '+', '09.', '3)', '10.'],
      );
    });

    test('a parenthesis item needs a space after its marker', () {
      final doc = _parse('1)a\n');
      expect(doc.nodes, isEmpty);
      expect(doc.offMap.paragraphs, 1);
    });
  });

  group('nesting (R4, R5)', () {
    test('nesting follows the content column', () {
      final numbered = _parse('1. a\n   - b\n');
      expect(_texts(numbered.mainBranches), ['a']);
      expect(_texts(numbered.mainBranches.single.children), ['b']);

      final tab = _parse('- a\n\t- b\n');
      expect(_texts(tab.mainBranches), ['a']);
      expect(_texts(tab.mainBranches.single.children), ['b']);

      final short = _parse('1. a\n  - b\n');
      expect(_texts(short.mainBranches), ['a', 'b']);
      expect(short.mainBranches.first.children, isEmpty);
    });

    test(
      'list order is sibling order and nesting goes several levels deep',
      () {
        final doc = _parse(
          '- a\n'
          '  - b\n'
          '    - c\n'
          '  - d\n'
          '- e\n',
        );
        expect(_texts(doc.mainBranches), ['a', 'e']);
        final a = doc.mainBranches.first;
        expect(_texts(a.children), ['b', 'd']);
        expect(_texts(a.children.first.children), ['c']);
        expect(_all('- a\n  - b\n    - c\n  - d\n- e\n'), [
          'a',
          'b',
          'c',
          'd',
          'e',
        ]);
      },
    );

    test(
      'an item indented exactly to the parent content column is a child',
      () {
        // `- a` has content column 2; `10. a` has content column 4.
        expect(
          _parse('- a\n  - b\n').mainBranches.single.children,
          hasLength(1),
        );
        final ten = _parse('10. a\n    - b\n   - c\n');
        expect(_texts(ten.mainBranches.first.children), ['b']);
        expect(_texts(ten.mainBranches), ['a', 'c']);
      },
    );

    test('a wider gap after the marker moves the content column', () {
      // `-   a`: content column 4, so a two-space child is not nested.
      final doc = _parse('-   a\n  - b\n    - c\n');
      expect(_texts(doc.mainBranches), ['a', 'b']);
      expect(doc.mainBranches.first.contentColumn, 4);
      expect(doc.mainBranches.first.text, 'a');
      expect(_texts(doc.mainBranches[1].children), ['c']);
    });

    test('an outdent pops back to the right ancestor', () {
      final doc = _parse(
        '- a\n'
        '  - b\n'
        '    - c\n'
        '      - d\n'
        '  - e\n',
      );
      final a = doc.mainBranches.single;
      expect(_texts(a.children), ['b', 'e']);
    });
  });

  group('continuation lines (R8)', () {
    test('a continuation line does not break the parent', () {
      final doc = _parse('- a\n  note line\n  - b\n');
      final a = doc.mainBranches.single;
      expect(_texts(a.children), ['b']);
      expect(a.hasNote, isTrue);
      expect(a.noteLines, ['note line']);
      expect(a.children.single.hasNote, isFalse);
      expect(a.children.single.noteLines, isEmpty);
    });

    test('continuation rules for blank lines, lazy lines and headings', () {
      // An indented line after a blank line, at the content column.
      final afterBlank = _parse('- a\n\n  more\n- b\n');
      expect(_texts(afterBlank.mainBranches), ['a', 'b']);
      expect(afterBlank.mainBranches.first.noteLines, ['more']);
      expect(afterBlank.offMap.isEmpty, isTrue);

      // A plain line directly under the item text: lazy continuation.
      final lazy = _parse('- a\nlazy text\n- b\n');
      expect(_texts(lazy.mainBranches), ['a', 'b']);
      expect(lazy.mainBranches.first.hasNote, isTrue);
      expect(lazy.mainBranches.first.noteLines, ['lazy text']);
      expect(lazy.offMap.paragraphs, 0);

      // A heading directly under an item ends the list and is off the map.
      final heading = _parse('- a\n# Heading\n- b\n');
      expect(_texts(heading.mainBranches), ['a', 'b']);
      expect(heading.mainBranches.first.hasNote, isFalse);
      expect(heading.mainBranches.first.noteLines, isEmpty);
      expect(heading.offMap.headings, 1);
    });

    test('a line one column short of the content column after a blank line ends the list', () {
      // `1. a` has content column 3: two spaces is a paragraph.
      final short = _parse('1. a\n\n  words\n');
      expect(short.mainBranches.single.hasNote, isFalse);
      expect(short.offMap.paragraphs, 1);
      // Three spaces is a continuation line.
      final exact = _parse('1. a\n\n   words\n');
      expect(exact.mainBranches.single.noteLines, ['words']);
      expect(exact.offMap.isEmpty, isTrue);
    });

    test(
      'an unindented line after a blank line is a paragraph, not a note',
      () {
        final doc = _parse('- a\n\nwords\n');
        expect(doc.mainBranches.single.hasNote, isFalse);
        expect(doc.offMap.paragraphs, 1);
      },
    );

    test('a lazy line under a nested item belongs to that item', () {
      final doc = _parse('- a\n  - b\nlazy\n');
      final a = doc.mainBranches.single;
      expect(a.hasNote, isFalse);
      expect(a.children.single.noteLines, ['lazy']);
    });

    test('a lazy line continues after another continuation line', () {
      final doc = _parse('- a\n  first\nsecond\n');
      expect(doc.mainBranches.single.noteLines, ['first', 'second']);
    });

    test('after a blank line an indented line goes to the item whose content column it reaches', () {
      final doc = _parse('- a\n  - b\n\n  back\n');
      final a = doc.mainBranches.single;
      expect(a.noteLines, ['back']);
      expect(a.children.single.hasNote, isFalse);
    });

    test(
      'a note line deeper than the content column keeps its extra indent',
      () {
        final doc = _parse('- a\n    deeper\n');
        expect(doc.mainBranches.single.noteLines, ['  deeper']);
      },
    );

    test('a child after a note line still nests under the item', () {
      final doc = _parse(
        '- a\n  note one\n\n  note two\n  - b\n    - c\n- d\n',
      );
      final a = doc.mainBranches.first;
      expect(a.noteLines, ['note one', 'note two']);
      expect(_texts(a.children), ['b']);
      expect(_texts(a.children.single.children), ['c']);
      expect(_texts(doc.mainBranches), ['a', 'd']);
    });
  });

  group('display runs and links (R6)', () {
    test(
      'wikilinks show their alias or title and other markdown stays literal',
      () {
        final plain = _parse('- [[Lisbon stays]]\n').nodes.single;
        expect(plain.displayRuns, hasLength(1));
        expect(plain.displayRuns.single.kind, MindMapRunKind.link);
        expect(plain.displayRuns.single.text, 'Lisbon stays');
        expect(plain.displayRuns.single.target, 'Lisbon stays');
        expect(plain.links, ['Lisbon stays']);

        final alias = _parse('- [[Lisbon stays|stays]]\n').nodes.single;
        expect(alias.displayRuns.single.kind, MindMapRunKind.link);
        expect(alias.displayRuns.single.text, 'stays');
        expect(alias.displayRuns.single.target, 'Lisbon stays');

        final kind = _parse('- [[Lisbon stays~about|stays]]\n').nodes.single;
        expect(kind.displayRuns.single.kind, MindMapRunKind.link);
        expect(kind.displayRuns.single.text, 'stays');
        expect(kind.links, ['Lisbon stays']);

        final bold = _parse('- **bold** text\n').nodes.single;
        expect(bold.displayRuns, hasLength(1));
        expect(bold.displayRuns.single.kind, MindMapRunKind.plain);
        expect(bold.displayRuns.single.text, '**bold** text');
        expect(bold.displayRuns.single.target, isNull);
        expect(bold.links, isEmpty);
      },
    );

    test(
      'mixed text gives plain and link runs in order and links in order',
      () {
        final node = _parse(
          '- See [[Lisbon stays]] and [[Food spots|food]] soon\n',
        ).nodes.single;
        expect(
          [for (final r in node.displayRuns) (r.kind, r.text)],
          [
            (MindMapRunKind.plain, 'See '),
            (MindMapRunKind.link, 'Lisbon stays'),
            (MindMapRunKind.plain, ' and '),
            (MindMapRunKind.link, 'food'),
            (MindMapRunKind.plain, ' soon'),
          ],
        );
        expect(node.links, ['Lisbon stays', 'Food spots']);
        expect(node.text, 'See [[Lisbon stays]] and [[Food spots|food]] soon');
      },
    );

    test('a kind without an alias shows the title', () {
      final node = _parse('- [[Lisbon stays~about]]\n').nodes.single;
      expect(node.displayRuns.single.text, 'Lisbon stays');
      expect(node.displayRuns.single.kind, MindMapRunKind.link);
    });

    test('the central node gets display runs of its title', () {
      final doc = _parse('- a\n', title: 'Trip plan');
      expect(doc.central.displayRuns.single.text, 'Trip plan');
      expect(doc.central.displayRuns.single.kind, MindMapRunKind.plain);
    });
  });

  group('tasks (R11)', () {
    test('task boxes give open and done tasks with text a', () {
      for (final (body, task) in [
        ('- [ ] a', MindMapTask.open),
        ('- [x] a', MindMapTask.done),
        ('- [X] a', MindMapTask.done),
        ('* [ ] a', MindMapTask.open),
      ]) {
        final node = _parse(body).nodes.single;
        expect(node.task, task, reason: body);
        expect(node.text, 'a', reason: body);
        expect(node.marker, body.substring(0, 1), reason: body);
      }
    });

    test('a plain item is no task and a box without a space is text', () {
      expect(_parse('- a\n').nodes.single.task, MindMapTask.none);
      final glued = _parse('- [x]a\n').nodes.single;
      expect(glued.task, MindMapTask.none);
      expect(glued.text, '[x]a');
    });

    test('a task item keeps the item content column for its children', () {
      final doc = _parse('- [ ] a\n  - b\n');
      final a = doc.mainBranches.single;
      expect(a.contentColumn, 2);
      expect(_texts(a.children), ['b']);
    });
  });

  group('never on the map (R9, L26)', () {
    test('no node comes from fences, tables, headings, paragraphs, YAML, the footer or auto-added links', () {
      const body =
          '---\n'
          'kind: trip\n'
          '- yaml item\n'
          '---\n'
          '# - heading item\n'
          '\n'
          'A paragraph - with a dash\n'
          '\n'
          '```\n'
          '- fenced item\n'
          '1) fenced too\n'
          '```\n'
          '\n'
          '| - a | b |\n'
          '|---|---|\n'
          '| - c | d |\n'
          '\n'
          '- real\n'
          '\n'
          '## Auto-added links\n'
          '\n'
          '- [[Linked one]]\n'
          '- [[Linked two]]\n'
          '\n'
          '<!-- memex:topics -->\n'
          '- [[Footer item]]\n'
          '#trip\n';
      expect(_all(body), ['real']);
      expect(_main(body), ['real']);
    });

    test('a list after the auto-added links section ends is on the map', () {
      const body =
          '- a\n'
          '\n'
          '## Auto-added links\n'
          '\n'
          '- [[Linked]]\n'
          '\n'
          '# Next part\n'
          '- c\n';
      expect(_main(body), ['a', 'c']);
    });

    test('a marker line inside a fence does not start the footer', () {
      const body =
          '```\n'
          '<!-- memex:topics -->\n'
          '```\n'
          '- a\n';
      expect(_main(body), ['a']);
    });
  });

  group('off-map data (R10, L26)', () {
    test(
      'offMap counts one paragraph and one heading with the paragraph offset',
      () {
        const body =
            '- a\n'
            '\n'
            'Intro words\n'
            'more words\n'
            '\n'
            '## Plan\n'
            '\n'
            '- b\n';
        final off = _parse(body).offMap;
        expect(off.paragraphs, 1);
        expect(off.headings, 1);
        expect(off.tables, 0);
        expect(off.codeBlocks, 0);
        expect(off.yamlBlocks, 0);
        expect(off.offset, 5);
        expect(off.isEmpty, isFalse);
      },
    );

    test(
      'a list with a Note footer and auto-added links has an empty offMap',
      () {
        const body =
            '- a\n'
            '  - b\n'
            '\n'
            '## Auto-added links\n'
            '\n'
            '- [[Linked]]\n'
            '\n'
            '<!-- memex:topics -->\n'
            '[[Topic~about]]\n'
            '#tag\n';
        final off = _parse(body).offMap;
        expect(off.isEmpty, isTrue);
        expect(off.paragraphs, 0);
        expect(off.headings, 0);
        expect(off.offset, isNull);
      },
    );

    test('offMap counts tables, code blocks and the YAML block', () {
      const body =
          '---\n'
          'kind: trip\n'
          '---\n'
          '- a\n'
          '\n'
          '| a | b |\n'
          '|---|---|\n'
          '| 1 | 2 |\n'
          '\n'
          '```\n'
          'code\n'
          '```\n'
          '\n'
          '```\n'
          'more code\n'
          '```\n';
      final off = _parse(body).offMap;
      expect(off.yamlBlocks, 1);
      expect(off.tables, 1);
      expect(off.codeBlocks, 2);
      expect(off.paragraphs, 0);
      expect(off.headings, 0);
      expect(off.offset, 0);
      expect(off.isEmpty, isFalse);
    });

    test('offMap counts separate paragraphs and headings each', () {
      const body = 'One\n\nTwo\n# H1\n## H2\n- a\n';
      final off = _parse(body).offMap;
      expect(off.paragraphs, 2);
      expect(off.headings, 2);
      expect(off.offset, 0);
    });

    test('offMap offset counts CRLF bytes', () {
      final off = _parse('- a\r\n\r\nText\r\n').offMap;
      expect(off.paragraphs, 1);
      expect(off.offset, 7);
    });

    test('an empty body has no nodes and an empty offMap', () {
      final doc = _parse('');
      expect(doc.nodes, isEmpty);
      expect(doc.mainBranches, isEmpty);
      expect(doc.offMap.isEmpty, isTrue);
      expect(doc.central.text, 'Lisbon trip');
    });

    test('only one of the counts makes offMap non-empty', () {
      for (final body in [
        'para\n- a\n',
        '# h\n- a\n',
        '```\nx\n```\n- a\n',
        '| a | b |\n|---|---|\n- a\n',
        '---\nk: v\n---\n- a\n',
      ]) {
        expect(_parse(body).offMap.isEmpty, isFalse, reason: body);
        expect(_parse(body).offMap.offset, 0, reason: body);
      }
    });
  });

  group('paths (TD3, D14)', () {
    const body =
        '- A0\n'
        '- A1\n'
        '- A2\n'
        '  - B0\n'
        '    - C0\n'
        '    - C1\n';

    test('index keys and text paths follow the tree', () {
      final doc = _parse(body);
      expect(doc.central.indexKey, 'c');
      expect(doc.central.indexPath, isEmpty);
      expect(doc.central.textPath, isEmpty);
      final c1 = doc.mainBranches[2].children[0].children[1];
      expect(c1.text, 'C1');
      expect(c1.indexKey, '2.0.1');
      expect(c1.indexPath, [2, 0, 1]);
      expect(c1.textPath, ['A2', 'B0', 'C1']);
      expect(doc.mainBranches[1].indexKey, '1');
      expect(doc.mainBranches[1].textPath, ['A1']);
      expect(doc.mainBranches[0].indexKey, '0');
    });

    test('every node is reachable by its own text path', () {
      final doc = _parse(body);
      for (final node in doc.nodes) {
        expect(
          doc.nodeAtTextPath(node.textPath),
          same(node),
          reason: node.text,
        );
      }
      expect(doc.nodeAtTextPath(const []), same(doc.central));
      expect(doc.nodeAtTextPath(const ['A2', 'Nope']), isNull);
      expect(doc.nodeAtTextPath(const ['B0']), isNull);
    });

    test(
      'nodeAtTextPath returns the first of two siblings with equal text',
      () {
        final doc = _parse('- X\n  - one\n- X\n  - two\n- P\n  - Q\n  - Q\n');
        final x = doc.nodeAtTextPath(const ['X']);
        expect(x, same(doc.mainBranches[0]));
        expect(x!.firstLine, 0);
        final q = doc.nodeAtTextPath(const ['P', 'Q']);
        expect(q, same(doc.mainBranches[2].children[0]));
        expect(q!.firstLine, 5);
      },
    );
  });

  group('spans (D2, R12)', () {
    const body =
        '- A\n' //        0
        '  note one\n' // 1
        '\n' //           2
        '  note two\n' // 3
        '  - B\n' //      4
        '    1. C\n' //   5
        '    2. D\n' //   6
        '- E\n' //        7
        '\t- F\n'; //     8

    test('spans give first line, continuation lines, subtree end, indent, content column, marker and numbered run', () {
      final doc = _parse(body);
      final a = doc.mainBranches[0];
      final b = a.children.single;
      final c = b.children[0];
      final d = b.children[1];
      final e = doc.mainBranches[1];
      final f = e.children.single;

      expect((a.firstLine, a.subtreeEnd), (0, 7));
      expect(a.continuationLines, [1, 3]);
      expect((a.indent, a.contentColumn, a.marker), (0, 2, '-'));
      expect(a.numberedRun, isNull);

      expect((b.firstLine, b.subtreeEnd), (4, 7));
      expect(b.continuationLines, isEmpty);
      expect((b.indent, b.contentColumn), (2, 4));
      expect(b.numberedRun, isNull);

      expect((c.firstLine, c.subtreeEnd), (5, 6));
      expect((c.indent, c.contentColumn, c.marker), (4, 7, '1.'));
      expect(c.numberedRun, [5, 6]);
      expect((d.firstLine, d.subtreeEnd, d.marker), (6, 7, '2.'));
      expect(d.numberedRun, [5, 6]);

      expect((e.firstLine, e.subtreeEnd), (7, 9));
      expect((f.firstLine, f.subtreeEnd), (8, 9));
      expect((f.indent, f.contentColumn), (4, 6));
    });

    test('the subtree end stops before trailing blank lines', () {
      final doc = _parse('- a\n\n\n- b\n\n');
      expect(doc.mainBranches[0].subtreeEnd, 1);
      expect(doc.mainBranches[1].firstLine, 3);
      expect(doc.mainBranches[1].subtreeEnd, 4);
    });

    test('a bullet sibling breaks a numbered run', () {
      final doc = _parse('1. a\n2. b\n- c\n3. d\n');
      expect(doc.nodes[0].numberedRun, [0, 1]);
      expect(doc.nodes[1].numberedRun, [0, 1]);
      expect(doc.nodes[2].numberedRun, isNull);
      expect(doc.nodes[3].numberedRun, [3]);
    });

    test('numbered items in different parents are separate runs', () {
      final doc = _parse('1. a\n   1. b\n   2. c\n2. d\n');
      expect(doc.nodes[0].numberedRun, [0, 3]);
      expect(doc.nodes[1].numberedRun, [1, 2]);
      expect(doc.nodes[3].numberedRun, [0, 3]);
    });

    test('nodes are in body order', () {
      final doc = _parse(body);
      expect([for (final n in doc.nodes) n.firstLine], [0, 4, 5, 6, 7, 8]);
    });
  });

  group('CRLF (R13)', () {
    test('CRLF node texts and note lines hold no CR and the spans give back the exact bytes', () {
      const body = '- a\r\n  note\r\n  - b\r\n\r\n- c\r\nlazy\r\n';
      final doc = _parse(body);
      expect(_all(body), ['a', 'b', 'c']);
      for (final node in doc.nodes) {
        expect(node.text, isNot(contains('\r')), reason: node.text);
        for (final line in node.noteLines) {
          expect(line, isNot(contains('\r')));
        }
      }
      final a = doc.mainBranches[0];
      expect(a.noteLines, ['note']);
      expect(doc.mainBranches[1].noteLines, ['lazy']);
      expect(doc.lines.join(), body);
      expect(doc.lines[a.firstLine], '- a\r\n');
      expect(doc.lines[a.continuationLines.single], '  note\r\n');
      expect(
        doc.lines.sublist(a.firstLine, a.subtreeEnd).join(),
        '- a\r\n  note\r\n  - b\r\n',
      );
      expect(doc.lines, hasLength(6));
    });

    test('lines keep a missing final newline and mixed endings', () {
      const body = '- a\r\n- b\n- c';
      final doc = _parse(body);
      expect(doc.lines, ['- a\r\n', '- b\n', '- c']);
      expect(_all(body), ['a', 'b', 'c']);
    });
  });

  group('pinned parser choices (verify)', () {
    test(
      'a plain line goes to the deepest open item even at an ancestor indent',
      () {
        final doc = _parse('- a\n  - b\n  text\n');
        final a = doc.mainBranches.single;
        expect(a.hasNote, isFalse);
        expect(a.children.single.noteLines, ['text']);
      },
    );

    test('a fence line without a blank above goes to the item whose content column it reaches', () {
      final doc = _parse('- a\n  - b\n  ```\n  code\n  ```\n');
      final a = doc.mainBranches.single;
      expect(a.continuationLines, [2, 3, 4]);
      expect(a.children.single.hasNote, isFalse);
      expect(a.subtreeEnd, 5);
    });

    test('a fence opened as a continuation line keeps its inside lines whatever their indent', () {
      final doc = _parse('- a\n  ```\ncode\n```\n- b\n');
      final a = doc.mainBranches.first;
      expect(a.continuationLines, [1, 2, 3]);
      expect(a.noteLines, ['```', 'code', '```']);
      expect(a.subtreeEnd, 4);
      expect(_texts(doc.mainBranches), ['a', 'b']);
      expect(doc.offMap.isEmpty, isTrue);
    });

    test('a list marker inside a continuation fence is not an item', () {
      const body = '- a\n  ```\n- x\n  ```\n- b\n';
      final doc = _parse(body);
      expect(_all(body), ['a', 'b']);
      expect(doc.mainBranches.first.continuationLines, [1, 2, 3]);
    });

    test(
      'blank lines inside a continuation fence are not continuation lines',
      () {
        final doc = _parse('- a\n  ```\n  x\n\n  y\n  ```\n- b\n');
        final a = doc.mainBranches.first;
        expect(a.continuationLines, [1, 2, 4, 5]);
        expect(a.noteLines, ['```', 'x', 'y', '```']);
        expect(doc.mainBranches[1].firstLine, 6);
      },
    );

    test(
      'a line after a continuation fence closed goes back to the lazy rule',
      () {
        final doc = _parse('- a\n  ```\n  x\n  ```\ntext\n');
        final a = doc.mainBranches.single;
        expect(a.noteLines, ['```', 'x', '```', 'text']);
      },
    );

    test('a numbered run breaks when the delimiter changes', () {
      final doc = _parse('1. a\n2) b\n3) c\n');
      expect(doc.nodes[0].numberedRun, [0]);
      expect(doc.nodes[1].numberedRun, [1, 2]);
      expect(doc.nodes[2].numberedRun, [1, 2]);
    });

    test('a numbered run breaks between lists split by an off-map block', () {
      final doc = _parse('1. a\n2. b\n\n# Heading\n\n3. c\n');
      expect(doc.nodes[0].numberedRun, [0, 1]);
      expect(doc.nodes[1].numberedRun, [0, 1]);
      expect(doc.nodes[2].numberedRun, [5]);
    });

    test('a blank line alone does not break a numbered run', () {
      final doc = _parse('1. a\n\n2. b\n');
      expect(doc.nodes[0].numberedRun, [0, 2]);
      expect(doc.nodes[1].numberedRun, [0, 2]);
    });

    test('quote lines count as one paragraph per block of prose lines', () {
      final doc = _parse('> quoted\n> more\nplain\n\nlast\n');
      expect(doc.offMap.paragraphs, 2);
      expect(doc.offMap.headings, 0);
      expect(doc.offMap.offset, 0);
    });

    test('a rule line counts as a paragraph with its own offset', () {
      final doc = _parse('- a\n\n---\n\nword\n');
      expect(doc.offMap.paragraphs, 2);
      expect(doc.offMap.offset, '- a\n\n'.length);
    });

    test('a tab that crosses the content column leaves its extra columns as spaces', () {
      expect(_parse('- a\n\tx\n').mainBranches.single.noteLines, ['  x']);
      expect(_parse('1. a\n\tx\n').mainBranches.single.noteLines, [' x']);
      expect(_parse('- a\n\t\tx\n').mainBranches.single.noteLines, ['  \tx']);
    });

    test('a tab indent adds four columns to the item indent', () {
      final doc = _parse('\t- a\n');
      expect(doc.nodes.single.indent, 4);
      expect(doc.nodes.single.contentColumn, 6);
    });

    test('an Auto-added heading inside a fence or the frontmatter starts no section', () {
      final fenced = _parse('- a\n\n```\n## Auto-added links\n```\n\n- b\n');
      expect(_texts(fenced.mainBranches), ['a', 'b']);
      expect(fenced.offMap.codeBlocks, 1);
      final yaml = _parse('---\nnote: x\n## Auto-added links\n---\n- a\n');
      expect(_texts(yaml.mainBranches), ['a']);
      expect(yaml.offMap.yamlBlocks, 1);
    });

    test('the central node has no lines and no marker', () {
      final c = _parse('- a\n').central;
      expect((c.firstLine, c.subtreeEnd, c.marker), (-1, -1, ''));
      expect(c.indexPath, isEmpty);
      expect(c.textPath, isEmpty);
      expect(c.numberedRun, isNull);
      expect(c.continuationLines, isEmpty);
      expect(c.hasNote, isFalse);
      expect(c.task, MindMapTask.none);
    });

    test('a parenthesis marker needs one to nine digits and a space', () {
      expect(_all('123456789) a\n'), ['a']);
      expect(_parse('1234567890) a\n').nodes, isEmpty);
      expect(_parse('1)\n').nodes, isEmpty);
      expect(_parse(') a\n').nodes, isEmpty);
      expect(_parse('1] a\n').nodes, isEmpty);
    });

    test('a marker with no text gives an empty text and a content column past the marker', () {
      final doc = _parse('- \n  - b\n');
      final a = doc.mainBranches.single;
      expect(a.text, '');
      expect(a.contentColumn, 2);
      expect(_texts(a.children), ['b']);
    });

    test('more than four spaces after the marker give a one-column gap', () {
      final five = _parse('-     a\n').nodes.single;
      expect(five.contentColumn, 2);
      expect(five.text, '    a');
      final four = _parse('-    a\n').nodes.single;
      expect(four.contentColumn, 5);
      expect(four.text, 'a');
    });

    test(
      'a task box alone or followed by text is a task and glued text is not',
      () {
        final alone = _parse('- [ ]\n').nodes.single;
        expect((alone.task, alone.text), (MindMapTask.open, ''));
        final doneAlone = _parse('- [x]\n').nodes.single;
        expect((doneAlone.task, doneAlone.text), (MindMapTask.done, ''));
        final numbered = _parse('1. [x] a\n').nodes.single;
        expect((numbered.task, numbered.text), (MindMapTask.done, 'a'));
        final other = _parse('- [y] a\n').nodes.single;
        expect((other.task, other.text), (MindMapTask.none, '[y] a'));
        final short = _parse('- [x\n').nodes.single;
        expect((short.task, short.text), (MindMapTask.none, '[x'));
      },
    );

    test('toString names the node and the run', () {
      final node = _parse('- [[Lisbon]] a\n').nodes.single;
      expect(node.toString(), 'MindMapNode(0, [[Lisbon]] a)');
      expect(
        node.displayRuns.first.toString(),
        'MindMapRun(link, Lisbon, Lisbon)',
      );
      expect(node.displayRuns.last.toString(), 'MindMapRun(plain,  a, null)');
    });

    test('nodeAtTextPath of an empty path is the central node and an unknown path is null', () {
      final doc = _parse('- a\n  - b\n');
      expect(doc.nodeAtTextPath([]), same(doc.central));
      expect(doc.nodeAtTextPath(['a', 'x']), isNull);
      expect(doc.nodeAtTextPath(['x', 'b']), isNull);
    });
  });
  group('noteText keeps the blank-line gaps (R46)', () {
    String noteOf(String body) => _parse(body).mainBranches.first.noteText;

    test('noteText keeps one empty line between two note paragraphs', () {
      final node = _parse('- a\n  p1\n\n  p2\n').mainBranches.single;
      expect(node.noteText, 'p1\n\np2');
      // noteLines stays the non-blank lines.
      expect(node.noteLines, ['p1', 'p2']);
    });

    test('noteText keeps each blank line between two note lines', () {
      expect(noteOf('- a\n  p1\n\n\n  p2\n'), 'p1\n\n\np2');
      expect(noteOf('- a\n  p1\n   \n\t\n  p2\n'), 'p1\n\n\np2');
    });

    test('noteText keeps blank lines inside a continuation fence', () {
      const body = '- a\n  ```\n  x\n\n  y\n  ```\n';
      expect(noteOf(body), '```\nx\n\ny\n```');
      expect(_parse(body).mainBranches.single.noteLines, [
        '```',
        'x',
        'y',
        '```',
      ]);
    });

    test(
      'noteText stands one empty line for a child between two note lines',
      () {
        final doc = _parse('- a\n  one\n  - b\n\n  two\n');
        expect(doc.mainBranches.single.noteText, 'one\n\ntwo');
        // A child with several lines and blanks still gives one empty line.
        final many = _parse(
          '- a\n  one\n  - b\n    bnote\n\n    more\n\n  two\n',
        );
        expect(many.mainBranches.single.noteText, 'one\n\ntwo');
        // A plain line right after the child is the child's lazy line, not a.
        final lazy = _parse('- a\n  one\n  - b\n  two\n').mainBranches.single;
        expect(lazy.noteText, 'one');
        expect(lazy.children.single.noteText, 'two');
      },
    );

    test('noteText never starts or ends with a blank line', () {
      expect(noteOf('- a\n\n  more\n'), 'more');
      expect(noteOf('- a\n  more\n\n\n- b\n'), 'more');
      expect(noteOf('- a\n\n  more\n\n'), 'more');
    });

    test('noteText joins lazy lines and is empty without a note', () {
      expect(noteOf('- a\n  first\nsecond\n'), 'first\nsecond');
      expect(noteOf('- a\n'), '');
      expect(noteOf('- a\n  - b\n'), '');
      expect(noteOf('- a\n\n- b\n'), '');
    });

    test('noteText of CRLF text holds no CR', () {
      final text = noteOf('- a\r\n  p1\r\n\r\n  p2\r\n');
      expect(text, 'p1\n\np2');
      expect(text, isNot(contains('\r')));
    });

    test('noteText is per item and strips only its own content column', () {
      final doc = _parse('1. a\n   p1\n\n   p2\n2. b\n   q\n');
      expect(doc.mainBranches[0].noteText, 'p1\n\np2');
      expect(doc.mainBranches[1].noteText, 'q');
      final nested = _parse('- a\n  - b\n    n1\n\n      n2\n');
      expect(nested.nodes[1].noteText, 'n1\n\n  n2');
      expect(nested.nodes[0].noteText, '');
    });

    test('noteText of a node built by hand defaults to empty', () {
      const node = MindMapNode(text: 'x', displayRuns: [], links: []);
      expect(node.noteText, '');
    });
  });
}
