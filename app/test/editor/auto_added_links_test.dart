// WI #355 (ruling D1): the `## Auto-added links` finder and the Note footer
// split, moved out of state/echo_link_actions.dart as public pure functions.
// carryAutoAddedLinks keeps its behaviour (test/state/echo_link_actions_test.dart
// passes unchanged).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/auto_added_links.dart';

void main() {
  test('autoAddedLinksHeading is the add-link section heading', () {
    expect(autoAddedLinksHeading, '## Auto-added links');
  });

  group('splitNoteFooter', () {
    test('splitNoteFooter splits at the Note footer marker byte for byte', () {
      const body = '- a\n\nwords\n';
      const footer = '<!-- memex:topics -->\n[[Topic~about]]\n\n#tag\nstray\n';
      final split = splitNoteFooter('$body$footer');
      expect(split.body, body);
      expect(split.footer, footer);

      const crlf = '- a\r\n\r\n<!-- memex:topics -->\r\n#tag';
      final crlfSplit = splitNoteFooter(crlf);
      expect(crlfSplit.body, '- a\r\n\r\n');
      expect(crlfSplit.footer, '<!-- memex:topics -->\r\n#tag');
    });

    test('splitNoteFooter without a footer gives the whole text as body', () {
      for (final text in [
        '',
        '- a\n',
        '```\n<!-- memex:topics -->\n```\n',
        'text <!-- memex:topics -->\n',
      ]) {
        final split = splitNoteFooter(text);
        expect(split.body, text, reason: text);
        expect(split.footer, '', reason: text);
      }
    });
  });

  group('section range', () {
    test('autoAddedLinksStart finds the heading line or gives -1', () {
      expect(
        autoAddedLinksStart(['- a', '', '## Auto-added links', '- [[X]]']),
        2,
      );
      expect(autoAddedLinksStart(['## Auto-added links  ', '- [[X]]']), 0);
      expect(autoAddedLinksStart(['  ## Auto-added links']), 0);
      expect(autoAddedLinksStart(['## Auto-added links\r']), 0);
      expect(
        autoAddedLinksStart([
          '- a',
          '## Auto added links',
          '# Auto-added links',
        ]),
        -1,
      );
      expect(autoAddedLinksStart(const []), -1);
      expect(
        autoAddedLinksStart(['## Auto-added links', '', '## Auto-added links']),
        0,
      );
    });

    test('autoAddedLinksEnd stops at the next level 1 or 2 heading or any triple hash line', () {
      const head = '## Auto-added links';
      expect(autoAddedLinksEnd([head, '', '- [[X]]', '# Next', '- b'], 0), 3);
      expect(autoAddedLinksEnd([head, '- [[X]]', '## Next'], 0), 2);
      expect(autoAddedLinksEnd([head, '- [[X]]', '###Deeper'], 0), 2);
      expect(autoAddedLinksEnd([head, '- [[X]]', '#### Deeper'], 0), 2);
      // Not headings of depth 1 or 2: a tag, `#` alone, `##x`, an indented
      // heading.
      expect(
        autoAddedLinksEnd([
          head,
          '#tag',
          '#',
          '##x',
          ' # Indented',
          '- [[Y]]',
        ], 0),
        6,
      );
      expect(autoAddedLinksEnd([head], 0), 1);
      // The search starts below [start].
      expect(autoAddedLinksEnd(['# Top', head, '- [[X]]'], 1), 3);
      expect(autoAddedLinksEnd(['- a', '# One', head, 'x', '## Two'], 2), 4);
    });
  });

  group('autoAddedLinksLines', () {
    test('autoAddedLinksLines gives the non-blank lines of the section', () {
      const body =
          '- a\n'
          '\n'
          '## Auto-added links\n'
          '\n'
          '- [[One]]\n'
          '   \n'
          '- [[Two]]  \n'
          '\n'
          '## After\n'
          '- [[Three]]\n';
      expect(autoAddedLinksLines(body), ['- [[One]]', '- [[Two]]  ']);
    });

    test(
      'autoAddedLinksLines is empty without a section or with an empty one',
      () {
        // A section right under the heading, then the empty cases.
        expect(autoAddedLinksLines('## Auto-added links\n- [[X]]\n# Next\n'), [
          '- [[X]]',
        ]);
        expect(autoAddedLinksLines('- a\n- [[X]]\n'), isEmpty);
        expect(autoAddedLinksLines(''), isEmpty);
        expect(
          autoAddedLinksLines('## Auto-added links\n\n\n# Next\n- [[X]]\n'),
          isEmpty,
        );
        expect(autoAddedLinksLines('## Auto-added links'), isEmpty);
      },
    );
  });

  group('the move (D1)', () {
    test('echo_link_actions no longer declares the finder and calls auto_added_links', () {
      // `flutter test` runs with the package root (`app/`) as cwd.
      final source = File('lib/src/state/echo_link_actions.dart')
          .readAsStringSync();
      expect(source, contains('String carryAutoAddedLinks('));
      for (final name in [
        '_autoAddedHeading',
        '_autoAddedStart',
        '_autoAddedEnd',
        '_autoAddedLines',
        '_splitFooter',
      ]) {
        expect(source, isNot(contains(name)), reason: name);
      }
      expect(source, contains('auto_added_links.dart'));
    });
  });
}
