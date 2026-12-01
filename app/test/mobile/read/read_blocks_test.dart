// WI #260 (B3) AC1, Spec #248 Req 31 + Testing Strategy: the read view's
// pure block model, built from the `editor/` parsers, maps a note body to
// its blocks in body order and leaves the footer out.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/read/read_blocks.dart';

import '../../support/mobile_read_rig.dart';

String _describe(ReadBlock b) => '${b.kind.name}:${b.text}';

/// The one block of [kind] in [blocks] (an assertion, not a StateError, when
/// there is none).
ReadBlock _only(List<ReadBlock> blocks, ReadBlockKind kind) {
  final found = blocks.where((b) => b.kind == kind).toList();
  expect(found, hasLength(1), reason: 'one ${kind.name} block');
  return found.single;
}

void main() {
  group('AC1 block model', () {
    test('the block model maps the fixture note to its blocks in body order without the footer', () {
      // Built at run time from a non-const body.
      final body = [readNoteBody].join();
      final blocks = buildReadBlocks(body, isDaily: false);

      expect(blocks.map((b) => b.kind).toList(), [
        ReadBlockKind.heading,
        ReadBlockKind.bullet,
        ReadBlockKind.bullet,
        ReadBlockKind.numbered,
        ReadBlockKind.numbered,
        ReadBlockKind.task,
        ReadBlockKind.task,
        ReadBlockKind.quote,
        ReadBlockKind.paragraph,
        ReadBlockKind.code,
        ReadBlockKind.table,
        ReadBlockKind.image,
        ReadBlockKind.heading,
        ReadBlockKind.transclusion,
        ReadBlockKind.file,
      ], reason: blocks.map(_describe).join('\n'));

      expect(blocks[0].level, 2);
      expect(blocks[0].text, 'Feeding');
      expect(
        blocks[1].text,
        'Discard all but 50 g, then feed with [[Rye ratios]] flour.',
      );
      expect(blocks[2].text, 'Keep it at 24°C until it peaks.');
      expect(blocks[3].number, '1');
      expect(blocks[3].text, 'Mix the levain');
      expect(blocks[4].number, '2');
      expect(blocks[4].text, 'Rest overnight');
      expect(blocks[7].text, 'Smell is the best timer.');
      expect(blocks[12].level, 2);
      expect(blocks[12].text, 'Log');
    });

    test('task items carry their checked state and source row', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final tasks = blocks.where((b) => b.kind == ReadBlockKind.task).toList();

      expect(tasks, hasLength(2));
      expect(tasks[0].text, 'Order more rye flour');
      expect(tasks[0].done, isFalse);
      expect(tasks[0].sourceRow, 5);
      expect(tasks[1].text, 'Label the jar with the feed time');
      expect(tasks[1].done, isTrue);
      expect(tasks[1].sourceRow, 6);
    });

    test('items carry the body line they came from as their source row', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final rows = {
        for (final b in blocks)
          if (b.sourceRow != null) b.text: b.sourceRow,
      };
      expect(rows['Keep it at 24°C until it peaks.'], 2);
      expect(rows['Rest overnight'], 4);
      expect(rows['Smell is the best timer.'], 8);
    });

    test(
      'a capital X task is done and an indented task keeps its own line',
      () {
        final body = [
          'Intro',
          '- [X] Shaped',
          '  - [ ] Score the loaf',
        ].join('\n');
        final tasks = buildReadBlocks(
          body,
          isDaily: false,
        ).where((b) => b.kind == ReadBlockKind.task).toList();
        expect(tasks.map((t) => (t.text, t.done, t.sourceRow)), [
          ('Shaped', true, 1),
          ('Score the loaf', false, 2),
        ]);
      },
    );

    test(
      'a paragraph splits into text, code span, wikilink and link spans',
      () {
        final blocks = buildReadBlocks(readNoteBody, isDaily: false);
        final paragraph = _only(blocks, ReadBlockKind.paragraph);
        expect(paragraph.spans, const [
          ReadSpan(ReadSpanKind.text, 'Use '),
          ReadSpan(ReadSpanKind.code, '100 g'),
          ReadSpan(ReadSpanKind.text, ' water. See '),
          ReadSpan(
            ReadSpanKind.wikilink,
            'Bakers percentages',
            target: 'Bakers percentages',
          ),
          ReadSpan(ReadSpanKind.text, ' and '),
          ReadSpan(
            ReadSpanKind.link,
            'the rye guide',
            target: 'https://example.com/rye',
          ),
          ReadSpan(ReadSpanKind.text, '.'),
        ]);
      },
    );

    test('a bullet with a wikilink has a wikilink span to its title', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final bullet = blocks.where((b) => b.kind == ReadBlockKind.bullet);
      expect(bullet, isNotEmpty);
      expect(bullet.first.spans, const [
        ReadSpan(ReadSpanKind.text, 'Discard all but 50 g, then feed with '),
        ReadSpan(ReadSpanKind.wikilink, 'Rye ratios', target: 'Rye ratios'),
        ReadSpan(ReadSpanKind.text, ' flour.'),
      ]);
    });

    test('an aliased wikilink shows its alias and targets its title', () {
      final blocks = buildReadBlocks(
        'Ask [[Rye ratios~about|the ratio note]] first',
        isDaily: false,
      );
      expect(blocks, hasLength(1));
      expect(
        blocks.single.spans,
        contains(
          const ReadSpan(
            ReadSpanKind.wikilink,
            'the ratio note',
            target: 'Rye ratios',
          ),
        ),
      );
    });

    test('emphasis, strike and inline tags become their own spans', () {
      final blocks = buildReadBlocks(
        'Mix **well** then ~~wait~~ #proof',
        isDaily: false,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.kind, ReadBlockKind.paragraph);
      expect(blocks.single.spans, const [
        ReadSpan(ReadSpanKind.text, 'Mix '),
        ReadSpan(ReadSpanKind.bold, 'well'),
        ReadSpan(ReadSpanKind.text, ' then '),
        ReadSpan(ReadSpanKind.strike, 'wait'),
        ReadSpan(ReadSpanKind.text, ' '),
        ReadSpan(ReadSpanKind.tag, '#proof'),
      ]);
    });

    test('a fenced code block keeps the lines between its fences', () {
      final blocks = buildReadBlocks(
        ['```', 'feed: 50/50/50', 'rest: 4h', '```'].join('\n'),
        isDaily: false,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.kind, ReadBlockKind.code);
      expect(blocks.single.text, 'feed: 50/50/50\nrest: 4h');
    });

    test('a table block holds its cells header row first', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final table = _only(blocks, ReadBlockKind.table);
      expect(table.cells, [
        ['Flour', 'Water', 'Result'],
        ['100% white', '70%', 'open crumb'],
        ['80/20 rye', '75%', 'dense, sour'],
        ['100% rye', '85%', 'brick'],
      ]);
    });

    test('a transclusion block carries its source day and block ids', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final card = _only(blocks, ReadBlockKind.transclusion);
      expect(card.date, '2026-11-28');
      expect(card.from, 'b1');
      expect(card.to, isNull);

      final range = buildReadBlocks(
        'Before\n![[2026-11-27#^a1..^a3]]\nAfter',
        isDaily: false,
      );
      expect(range.map((b) => b.kind), [
        ReadBlockKind.paragraph,
        ReadBlockKind.transclusion,
        ReadBlockKind.paragraph,
      ]);
      expect(range[1].date, '2026-11-27');
      expect(range[1].from, 'a1');
      expect(range[1].to, 'a3');
    });

    test('an image Attachment line is an image block and any other is a file block', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final image = _only(blocks, ReadBlockKind.image);
      expect(image.path, readImagePath);
      expect(image.name, readImageName);
      final file = _only(blocks, ReadBlockKind.file);
      expect(file.path, readFilePath);
      expect(file.name, readFileName);
    });

    test('each inline image extension in any case is an image block', () {
      for (final name in ['a.png', 'b.JPG', 'c.jpeg', 'd.gif', 'e.webp']) {
        final path = 'objects/ab/$readImageHash/$name';
        final blocks = buildReadBlocks('![]($path)', isDaily: false);
        expect(blocks, hasLength(1), reason: name);
        expect(blocks.single.kind, ReadBlockKind.image, reason: name);
        expect(blocks.single.path, path, reason: name);
      }
      final pdf = buildReadBlocks('![]($readFilePath)', isDaily: false);
      expect(pdf.map((b) => b.kind), [ReadBlockKind.file]);
    });

    test('the Note footer gives no block', () {
      final blocks = buildReadBlocks(readNoteBody, isDaily: false);
      final all = blocks
          .map((b) => [b.text, ...b.spans.map((s) => s.text)].join())
          .join('\n');
      expect(all, isNot(contains('Baking')));
      expect(all, isNot(contains('Kitchen')));
      expect(all, isNot(contains('fermentation')));
      expect(all, isNot(contains('memex:topics')));
      expect(blocks.map((b) => b.kind).lastOrNull, ReadBlockKind.file);
    });

    test('a daily note footer gives no block', () {
      const daily =
          'Played the prototype for an hour.\n'
          '<!-- memex:topics -->\n'
          '[[Economy Design~about]]\n';
      final blocks = buildReadBlocks(daily, isDaily: true);
      expect(blocks.map(_describe), [
        'paragraph:Played the prototype for an hour.',
      ]);
    });

    test(
      'a daily note footer starts at its first marker even inside fenced code',
      () {
        const body =
            'Before the fence\n'
            '```\n'
            '<!-- memex:topics -->\n'
            'inside the fence\n'
            '```\n'
            'After the fence\n'
            '<!-- memex:topics -->\n'
            '[[Baking~about]]\n';
        final daily = buildReadBlocks(body, isDaily: true);
        final note = buildReadBlocks(body, isDaily: false);

        expect(daily.map(_describe), [
          'paragraph:Before the fence',
          'code:',
        ], reason: 'the cut leaves the fence open and empty');
        expect(note.map(_describe), [
          'paragraph:Before the fence',
          'code:<!-- memex:topics -->\ninside the fence',
          'paragraph:After the fence',
        ]);
        expect(
          daily.map(_describe),
          isNot(note.map(_describe)),
          reason: 'the daily split differs from the Note split',
        );
      },
    );

    test(
      'a footer marker inside fenced code is body text of a non-daily note',
      () {
        const body =
            '```\n'
            '<!-- memex:topics -->\n'
            '```\n'
            'After the fence\n'
            '<!-- memex:topics -->\n'
            '[[Baking~about]]\n';
        final blocks = buildReadBlocks(body, isDaily: false);
        expect(blocks.map(_describe), [
          'code:<!-- memex:topics -->',
          'paragraph:After the fence',
        ]);
      },
    );

    test('an escaped character merges into the text around it', () {
      expect(readSpans(r'a\*b'), const [ReadSpan(ReadSpanKind.text, 'a*b')]);
    });

    test('an escaped character inside emphasis merges into that emphasis', () {
      expect(readSpans(r'**a\*b**'), const [
        ReadSpan(ReadSpanKind.bold, 'a*b'),
      ]);
      expect(readSpans(r'~~a\*b~~'), const [
        ReadSpan(ReadSpanKind.strike, 'a*b'),
      ]);
    });

    test('adjacent wikilinks to one title stay two spans', () {
      expect(readSpans('[[Rye ratios]][[Rye ratios]]'), const [
        ReadSpan(ReadSpanKind.wikilink, 'Rye ratios', target: 'Rye ratios'),
        ReadSpan(ReadSpanKind.wikilink, 'Rye ratios', target: 'Rye ratios'),
      ]);
    });

    test(
      'an unclosed code fence drops the empty line after its last terminator',
      () {
        final blocks = buildReadBlocks(
          '```\nfeed: 50/50\nrest: 4h\n',
          isDaily: false,
        );
        expect(blocks, hasLength(1));
        expect(blocks.single.kind, ReadBlockKind.code);
        expect(blocks.single.text, 'feed: 50/50\nrest: 4h');
      },
    );

    test(
      'an unclosed code fence keeps its own blank lines but not the final one',
      () {
        final blocks = buildReadBlocks('```\nfeed\n\nrest\n', isDaily: false);
        expect(blocks.single.text, 'feed\n\nrest');
        final trailing = buildReadBlocks('```\nfeed\n\n', isDaily: false);
        expect(trailing.single.text, 'feed\n');
      },
    );

    test('a closed code fence keeps a blank last code line', () {
      final blocks = buildReadBlocks('```\nfeed\n\n```\nafter', isDaily: false);
      expect(blocks.map(_describe), ['code:feed\n', 'paragraph:after']);
    });

    test('blank lines give no block', () {
      final blocks = buildReadBlocks('\n\nOnly line\n\n\n', isDaily: false);
      expect(blocks.map(_describe), ['paragraph:Only line']);
    });
  });

  group('Q4 openable link schemes', () {
    test('http https and mailto urls are openable in any case', () {
      for (final url in [
        'http://example.com',
        'https://example.com/a?b=c',
        'mailto:a@example.com',
        'HTTPS://Example.com/A',
        'Http://example.com',
        'MAILTO:a@example.com',
        'MailTo:a@example.com',
      ]) {
        expect(isOpenableUrl(url), isTrue, reason: url);
      }
    });

    test('any other scheme or no scheme is not openable', () {
      for (final url in [
        'openmemex://connect?server=x',
        'javascript:void0',
        'JAVASCRIPT:void0',
        'tel:+15550100',
        'sms:+15550100',
        'file:///etc/hosts',
        'custom-app://open/x',
        'httpx://example.com',
        'xhttps://example.com',
        'ftp://example.com',
        'example.com/page',
        'attachments/a.pdf',
        '/vaults/notes/a.png',
        ':foo',
        '://example.com',
        '',
        'https',
        ' https://example.com',
      ]) {
        expect(isOpenableUrl(url), isFalse, reason: '"$url"');
      }
    });
  });
}
