// WI #309 (Spec #299 Req 17, ruling D15): the read view's blocks and spans
// carry the markdown offsets they were built from, outside `==`/`hashCode`,
// so a position in a block's shown text maps back to its offset in the
// person section (the body without its footer), with the markup before it
// (emphasis, code, link and wikilink brackets, escapes, item markers)
// accounted for.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobilePersonText;
import 'package:open_memex_app/src/mobile/read/read_blocks.dart';

import '../../support/mobile_read_rig.dart' show readFilePath, readImagePath;

/// The shown text of [block]: its spans' texts joined, as the read view
/// draws it.
String _shown(ReadBlock block) => block.spans.map((s) => s.text).join();

/// The one block of [kind] in [blocks].
ReadBlock _only(List<ReadBlock> blocks, ReadBlockKind kind) {
  final found = blocks.where((b) => b.kind == kind).toList();
  expect(found, hasLength(1), reason: 'one ${kind.name} block');
  return found.single;
}

/// Expects every character of [word] in [block]'s shown text to map to the
/// same character of [word] in [source].
void _expectWordMaps(ReadBlock block, String source, String word) {
  final shown = _shown(block);
  final at = shown.indexOf(word);
  expect(at, isNonNegative, reason: '"$word" is shown in "$shown"');
  final from = source.indexOf(word);
  expect(from, isNonNegative, reason: '"$word" is in the source');
  for (var k = 0; k < word.length; k++) {
    expect(
      readSourceOffset(block, at + k),
      from + k,
      reason: 'character $k of "$word" (shown at ${at + k})',
    );
  }
}

/// The offset just past the content of [line] in [source].
int _endOf(String source, String line) {
  final at = source.indexOf(line);
  expect(at, isNonNegative, reason: '"$line" is in the source');
  return at + line.length;
}

void main() {
  group('AC1 inline markup offsets', () {
    test('each word of a paragraph maps back past bold italic code link and wikilink markup', () {
      final body = [
        'Feed the **young** starter with _warm_ water and `50 g` of ',
        '[rye flour](https://example.com/rye) or ',
        '[[Rye ratios|the ratio note]] before noon.\n',
      ].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.paragraph,
      );

      for (final word in [
        'Feed',
        'young',
        'starter',
        'warm',
        'water',
        '50 g',
        'rye flour',
        'the ratio note',
        'before',
        'noon',
      ]) {
        _expectWordMaps(block, body, word);
      }
    });

    test('a span after bold markup starts at its first shown character and ends past its last', () {
      final body = ['Intro.\n', '\n', 'a **bold** b\n'].join();
      final block = buildReadBlocks(body, isDaily: false).last;

      expect(block.spans.map((s) => (s.kind, s.text)).toList(), [
        (ReadSpanKind.text, 'a '),
        (ReadSpanKind.bold, 'bold'),
        (ReadSpanKind.text, ' b'),
      ]);
      expect(block.spans.map((s) => s.sourceStart).toList(), [8, 12, 18]);
      expect(block.spans.map((s) => s.sourceEnd).toList(), [10, 16, 20]);
      expect(block.sourceStart, 8);
      expect(block.sourceEnd, 20);
    });

    test('readSpans offsets count from the base it is given', () {
      final base = int.parse('100');
      final spans = readSpans('x `code` y', base: base);

      expect(spans.map((s) => (s.kind, s.text)).toList(), [
        (ReadSpanKind.text, 'x '),
        (ReadSpanKind.code, 'code'),
        (ReadSpanKind.text, ' y'),
      ]);
      expect(spans.map((s) => s.sourceStart).toList(), [100, 103, 108]);
      expect(spans.map((s) => s.sourceEnd).toList(), [102, 107, 110]);
    });

    test('a span whose characters follow one another keeps no offsets list and a span with a gap lists each offset', () {
      final plain = readSpans('Feed the starter');
      expect(plain, hasLength(1));
      expect(
        plain.single.sourceOffsets,
        isNull,
        reason: 'consecutive characters need no list',
      );
      expect(plain.single.sourceOffsetAt(5), 5);

      // The escape's backslash lies between "x" and the star.
      final gap = readSpans('x\\*y');
      expect(gap.map((s) => s.text).join(), 'x*y');
      final listed = gap.where((s) => s.sourceOffsets != null).toList();
      expect(listed, hasLength(1), reason: 'the merged span has a gap');
      expect(listed.single.sourceOffsets, [0, 2, 3]);
      expect(listed.single.sourceOffsetAt(1), 2);
    });

    test('a word after an escaped character maps past the backslash', () {
      final body = ['Price \\*not\\* final today\n'].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.paragraph,
      );

      expect(_shown(block), 'Price *not* final today');
      expect(
        readSourceOffset(block, 6),
        7,
        reason: 'the escaped star, past its backslash',
      );
      _expectWordMaps(block, body, 'not');
      _expectWordMaps(block, body, 'today');
    });

    test(
      'a word on the second line of a paragraph maps across the line break',
      () {
        final body = [
          'Second paragraph line one\n',
          'continues on line two here\n',
        ].join();
        final block = _only(
          buildReadBlocks(body, isDaily: false),
          ReadBlockKind.paragraph,
        );

        _expectWordMaps(block, body, 'continues');
        _expectWordMaps(block, body, 'here');
        expect(
          readSourceOffset(block, _shown(block).indexOf('\n')),
          _endOf(body, 'Second paragraph line one'),
          reason: 'the shown line break is the end of the first line',
        );
        expect(block.sourceEnd, _endOf(body, 'continues on line two here'));
      },
    );

    test('a paragraph with CRLF line ends maps each line past its CR', () {
      final body = ['Rye line one\r\n', 'second line here\r\n'].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.paragraph,
      );

      _expectWordMaps(block, body, 'one');
      _expectWordMaps(block, body, 'second');
      _expectWordMaps(block, body, 'here');
      expect(
        readSourceOffset(block, _shown(block).indexOf('\n')),
        _endOf(body, 'Rye line one'),
      );
      expect(block.sourceEnd, _endOf(body, 'second line here'));
    });

    test('a shown index at a span start maps to that span and not to the end of the one before', () {
      final body = ['Note.\n', '\n', 'a **b** c\n'].join();
      final block = buildReadBlocks(body, isDaily: false).last;

      expect(_shown(block), 'a b c');
      expect(readSourceOffset(block, 0), 7, reason: 'a');
      expect(readSourceOffset(block, 1), 8, reason: 'the space before **');
      expect(readSourceOffset(block, 2), 11, reason: 'b, past the **');
      expect(readSourceOffset(block, 3), 14, reason: 'the space past **');
      expect(readSourceOffset(block, 4), 15, reason: 'c');
    });

    test('a shown index at the end of the text maps to the end of the block last line', () {
      final body = ['Note.\n', '\n', 'Feed at **noon**\n'].join();
      final block = buildReadBlocks(body, isDaily: false).last;
      final shown = _shown(block);

      expect(shown, 'Feed at noon');
      expect(
        readSourceOffset(block, shown.length - 1),
        body.indexOf('noon') + 3,
        reason: 'the last shown character',
      );
      expect(
        readSourceOffset(block, shown.length),
        _endOf(body, 'Feed at **noon**'),
        reason: 'past the last shown character: the end of the line',
      );
      expect(block.sourceEnd, _endOf(body, 'Feed at **noon**'));
    });
  });

  group('AC2 block markers', () {
    test('a heading maps past its hashes', () {
      final body = ['Intro.\n', '\n', '## Rye feeding schedule\n'].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.heading,
      );

      expect(block.sourceStart, body.indexOf('Rye feeding'));
      _expectWordMaps(block, body, 'schedule');
      expect(block.sourceEnd, _endOf(body, '## Rye feeding schedule'));
    });

    test(
      'a bullet and a nested bullet map past their markers and indentation',
      () {
        final body = [
          '- Keep the jar loosely covered\n',
          '  - Check the rise mark twice\n',
        ].join();
        final blocks = buildReadBlocks(body, isDaily: false);

        expect(blocks, hasLength(2));
        expect(blocks[0].sourceStart, body.indexOf('Keep'));
        expect(blocks[1].sourceStart, body.indexOf('Check'));
        _expectWordMaps(blocks[0], body, 'loosely');
        _expectWordMaps(blocks[1], body, 'rise');
        expect(blocks[1].sourceEnd, _endOf(body, 'Check the rise mark twice'));
      },
    );

    test('a numbered item maps past a two digit marker', () {
      final body = ['Notes.\n', '\n', '12. Stir in the second feed\n'].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.numbered,
      );

      expect(block.sourceStart, body.indexOf('Stir'));
      _expectWordMaps(block, body, 'second');
    });

    test('a task maps past its marker and box', () {
      final body = [
        '- [ ] Label the jar lid\n',
        '- [x] Wash the spoon\n',
      ].join();
      final blocks = buildReadBlocks(body, isDaily: false);

      expect(blocks, hasLength(2));
      expect(blocks[0].sourceStart, body.indexOf('Label'));
      expect(blocks[1].sourceStart, body.indexOf('Wash'));
      _expectWordMaps(blocks[0], body, 'lid');
      _expectWordMaps(blocks[1], body, 'spoon');
    });

    test('a quote maps past its marker', () {
      final body = ['Notes.\n', '\n', '> Bubbles mean it is ready\n'].join();
      final block = _only(
        buildReadBlocks(body, isDaily: false),
        ReadBlockKind.quote,
      );

      expect(block.sourceStart, body.indexOf('Bubbles'));
      _expectWordMaps(block, body, 'ready');
    });
  });

  group('AC4 block ends', () {
    test('each block ends at the end of its last line', () {
      final image = '![IMG_2041.jpg]($readImagePath)';
      final file = '[notes.pdf]($readFilePath)';
      final body = [
        '## Plan\n',
        '\n',
        'Morning feed.\n',
        '\n',
        '```\n',
        'feed: 50\n',
        '```\n',
        '\n',
        '| Flour | Water |\n',
        '|---|---|\n',
        '| rye | 80% |\n',
        '\n',
        '---\n',
        '\n',
        '$image\n',
        '\n',
        '![[2026-11-28#^b1]]\n',
        '\n',
        '$file\n',
      ].join();
      final blocks = buildReadBlocks(body, isDaily: false);

      expect(blocks.map((b) => b.kind).toList(), [
        ReadBlockKind.heading,
        ReadBlockKind.paragraph,
        ReadBlockKind.code,
        ReadBlockKind.table,
        ReadBlockKind.rule,
        ReadBlockKind.image,
        ReadBlockKind.transclusion,
        ReadBlockKind.file,
      ]);
      final codeEnd = body.indexOf('```\n\n|') + 3;
      expect(blocks[0].sourceEnd, _endOf(body, '## Plan'), reason: 'heading');
      expect(blocks[1].sourceEnd, _endOf(body, 'Morning feed.'));
      expect(blocks[2].sourceEnd, codeEnd, reason: 'the closing fence');
      expect(
        blocks[3].sourceEnd,
        _endOf(body, '| rye | 80% |'),
        reason: 'table',
      );
      expect(blocks[3].sourceStart, body.indexOf('| Flour'));
      expect(blocks[4].sourceEnd, _endOf(body, '---\n') - 1, reason: 'rule');
      expect(blocks[5].sourceEnd, _endOf(body, image), reason: 'image');
      expect(
        blocks[6].sourceEnd,
        _endOf(body, '![[2026-11-28#^b1]]'),
        reason: 'transclusion',
      );
      expect(blocks[7].sourceEnd, _endOf(body, file), reason: 'file');
    });

    test('offsets index the person section of a note with a footer and of a daily note', () {
      final note = [
        'Morning feed.\n',
        '\n',
        'Evening feed is due.\n',
        '<!-- memex:topics -->\n',
        '[[Baking~about]]\n',
        '#weekly\n',
      ].join();
      final notePerson = mobilePersonText(note, isDaily: false);
      final noteBlock = buildReadBlocks(note, isDaily: false).last;
      _expectWordMaps(noteBlock, notePerson, 'due');
      expect(noteBlock.sourceEnd, _endOf(notePerson, 'Evening feed is due.'));

      final daily = [
        'Moved the jar.\n',
        '\n',
        'Warm shelf today.\n',
        '<!-- memex:topics -->\n',
        '[[Baking~about]]\n',
      ].join();
      final dailyPerson = mobilePersonText(daily, isDaily: true);
      final dailyBlock = buildReadBlocks(daily, isDaily: true).last;
      _expectWordMaps(dailyBlock, dailyPerson, 'shelf');
      expect(dailyBlock.sourceEnd, _endOf(dailyPerson, 'Warm shelf today.'));
    });
  });

  group('AC7 equality ignores offsets', () {
    test('spans built at different offsets are equal with equal hash codes and keep their own offsets', () {
      final later = buildReadBlocks(
        ['Intro line.\n', '\n', 'Keep **it** warm\n'].join(),
        isDaily: false,
      ).last;
      final first = buildReadBlocks(
        ['Keep **it** warm\n'].join(),
        isDaily: false,
      ).single;

      expect(later.spans, first.spans);
      for (var i = 0; i < first.spans.length; i++) {
        expect(later.spans[i].hashCode, first.spans[i].hashCode);
      }
      expect(first.spans[1].sourceStart, 7);
      expect(later.spans[1].sourceStart, 20);
      expect(first.sourceStart, 0);
      expect(later.sourceStart, 13);

      // Built from run-time offsets.
      final at = later.spans[1].sourceStart;
      final moved = ReadSpan(
        ReadSpanKind.bold,
        'it',
        sourceStart: at + 5,
        sourceEnd: at + 7,
      );
      expect(moved, later.spans[1]);
      expect(moved.hashCode, later.spans[1].hashCode);
      expect(moved.sourceStart, isNot(later.spans[1].sourceStart));
    });
  });
}
