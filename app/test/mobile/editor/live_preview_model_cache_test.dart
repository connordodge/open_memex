// WI #302 (Spec #299 Reqs 20, 21; rulings D7, L8): the live-preview model's
// per-line cache. Work is counted with `LivePreviewModel.debugLinesParsed`
// (lines whose result the model computed rather than served from its
// cache), never wall-clock time. After any update the model must equal a
// fresh model of the same text.
//
// Invented note text only (the #120 long-note fixtures).
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/markdown_lines.dart'
    show debugClassifyLinesCalls;
import 'package:open_memex_app/src/mobile/editor/live_preview_model.dart';

import '../../support/long_note_fixtures.dart';

/// Updates [model] to [text], reads every line and the hidden ranges (so a
/// lazy model does its work too) and returns how many lines it parsed.
int _parse(LivePreviewModel model, String text) {
  final before = LivePreviewModel.debugLinesParsed;
  model.update(text);
  model.lines;
  model.hiddenRanges(focused: false);
  return LivePreviewModel.debugLinesParsed - before;
}

String _token(PreviewToken t) =>
    '${t.kind} ${t.span} hidden ${t.hidden} shown ${t.shown} '
    '${t.target} ${t.followable}';

/// Everything the model answers for its text, as comparable strings.
List<String> _snapshot(LivePreviewModel model) {
  final text = model.text;
  final selections = <SegmentSelection?>[
    null,
    const SegmentSelection.collapsed(0),
    SegmentSelection.collapsed(text.length ~/ 3),
    SegmentSelection.collapsed(text.length ~/ 2),
    SegmentSelection.collapsed(text.length),
    SegmentSelection(baseOffset: text.length ~/ 4, extentOffset: text.length),
  ];
  return [
    'text ${text.length}',
    for (final (i, l) in model.lines.indexed)
      'line $i ${l.kind} ${l.md} hidden ${l.hidden} '
          'image ${l.image?.target.path} cells ${l.cells} pipes ${l.pipes} '
          'tokens ${[for (final t in l.tokens) _token(t)]}',
    'tokens ${[for (final t in model.tokens) _token(t)]}',
    for (final focused in [true, false])
      for (final s in selections)
        '$s focused $focused hidden '
            '${model.hiddenRanges(selection: s, focused: focused)} lines '
            '${model.revealedLines(selection: s, focused: focused)} tokens '
            '${[for (final t in model.revealedTokens(selection: s, focused: focused)) _token(t)]}',
    for (var o = 0; o <= text.length; o += 97)
      'at $o ${switch (model.tokenAt(o)) {
        final t? => _token(t),
        null => 'none',
      }}',
  ];
}

/// A fresh model of [text]'s snapshot.
List<String> _fresh(String text) => _snapshot(LivePreviewModel()..update(text));

/// [text] with [insert] put at the end of line [line] (lines split at `\n`).
String _typeAtLineEnd(String text, int line, String insert) {
  final lines = text.split('\n');
  lines[line] = '${lines[line]}$insert';
  return lines.join('\n');
}

/// A 10-line note: a heading, prose and bullets, every line unique.
final String _tenLines = [
  '## Plans',
  'Speaker 1: the quiet lamp drifts slowly.',
  'Speaker 2: a brisk river waits nearby.',
  '- Speaker 3: an amber harbor hums again.',
  '- Speaker 4: the tall kettle turns softly.',
  'Speaker 5: a faint garden glows today.',
  '## More',
  'Speaker 6: the wooden ladder leans closely.',
  '- Speaker 7: a bright window rests alone.',
  'Speaker 8: the narrow bridge drifts warmly.',
].join('\n');

void main() {
  group('unchanged text (D7, AC 12)', () {
    for (final (name, kind) in [
      (
        'updating with unchanged text parses 0 lines on the prose long note',
        LongNoteKind.n1Plain120k,
      ),
      (
        'updating with unchanged text parses 0 lines on the bullets long note',
        LongNoteKind.n2Bullets120k,
      ),
    ]) {
      test(name, () {
        final note = longNote(kind);
        final model = LivePreviewModel();
        expect(_parse(model, note.text), note.lines.length);
        expect(model.lines, hasLength(note.lines.length));
        // The same text in a new string, as a controller rebuild passes it.
        final again = String.fromCharCodes(note.text.codeUnits);
        expect(_parse(model, again), 0);
        expect(_parse(model, note.text), 0);
        expect(model.lines, hasLength(note.lines.length));
      });
    }

    test('updating a 10 line note parses each line once then nothing', () {
      final model = LivePreviewModel();
      expect(_parse(model, _tenLines), 10);
      expect(_parse(model, _tenLines), 0);
    });

    for (final (name, kind) in [
      (
        'updating with unchanged text does not classify again on the prose long note',
        LongNoteKind.n1Plain120k,
      ),
      (
        'updating with unchanged text does not classify again on the bullets long note',
        LongNoteKind.n2Bullets120k,
      ),
    ]) {
      test(name, () {
        final note = longNote(kind);
        final model = LivePreviewModel();
        model.update(note.text);
        final lines = model.lines;
        final tokens = model.tokens;
        final base = model.hiddenRanges(focused: false);
        final before = debugClassifyLinesCalls;
        model.update(String.fromCharCodes(note.text.codeUnits));
        model.update(note.text);
        expect(debugClassifyLinesCalls, before);
        // The derived answers are the same objects, not rebuilt.
        expect(identical(model.lines, lines), isTrue);
        expect(identical(model.tokens, tokens), isTrue);
        expect(identical(model.hiddenRanges(focused: false), base), isTrue);
        // The control: a change does classify, and rebuilds the answers.
        model.update('${note.text}x');
        expect(debugClassifyLinesCalls, before + 1);
        expect(identical(model.lines, lines), isFalse);
      });
    }

    test('the first update with empty text still builds an empty model', () {
      final model = LivePreviewModel();
      final before = debugClassifyLinesCalls;
      model.update('');
      expect(debugClassifyLinesCalls, before + 1);
      expect(model.text, '');
      expect(_snapshot(model), _fresh(''));
    });

    test('the same new line typed twice in one update parses once', () {
      final model = LivePreviewModel();
      expect(_parse(model, _tenLines), 10);
      const added = 'A fresh **line** with [[Pear]]';
      final text = '$added\n$_tenLines\n$added';
      expect(_parse(model, text), 1);
      expect(_snapshot(model), _fresh(text));
      // From an empty model the same duplicate lines parse once, too.
      final empty = LivePreviewModel();
      expect(_parse(empty, 'same **b**\nsame **b**\nsame **b**'), 1);
      expect(empty.tokens, hasLength(3));
    });
  });

  group('one typed character (Reqs 20, 21, L8, AC 12)', () {
    for (final (name, kind) in [
      (
        'one character typed into a prose line of the prose long note parses exactly 1 line',
        LongNoteKind.n1Plain120k,
      ),
      (
        'one character typed into a prose line of the bullets long note parses exactly 1 line',
        LongNoteKind.n2Bullets120k,
      ),
    ]) {
      test(name, () {
        final note = longNote(kind);
        final model = LivePreviewModel();
        expect(_parse(model, note.text), note.lines.length);
        // A line in the middle of the note, not a heading.
        const line = 1507;
        expect(note.lines[line], isNot(startsWith('#')));
        final typed = _typeAtLineEnd(note.text, line, 'x');
        expect(_parse(model, typed), 1);
        // Mid-line, in another line.
        final at = typed.indexOf(note.lines[2213]) + 9;
        final again = typed.replaceRange(at, at, 'y');
        expect(_parse(model, again), 1);
        expect(_snapshot(model), _fresh(again));
      });
    }

    test('one character typed into a prose line of a 10 line note parses exactly 1 line', () {
      final model = LivePreviewModel();
      expect(_parse(model, _tenLines), 10);
      final typed = _typeAtLineEnd(_tenLines, 5, 'x');
      expect(_parse(model, typed), 1);
      final bullet = _typeAtLineEnd(typed, 8, 'z');
      expect(_parse(model, bullet), 1);
      expect(_snapshot(model), _fresh(bullet));
    });

    test('deleting a whole prose line parses 0 lines and shifts the offsets after it', () {
      final note = longNote(LongNoteKind.n1Plain120k);
      final model = LivePreviewModel();
      expect(_parse(model, note.text), note.lines.length);
      final lines = [...note.lines]..removeAt(1203);
      final shorter = lines.join('\n');
      expect(_parse(model, shorter), 0);
      expect(model.lines, hasLength(note.lines.length - 1));
      expect(_snapshot(model), _fresh(shorter));
    });

    test('a new line typed at the top parses only that line and shifts every offset', () {
      final model = LivePreviewModel();
      expect(_parse(model, _tenLines), 10);
      final text = 'First **new** line\n$_tenLines';
      expect(_parse(model, text), 1);
      expect(model.lines, hasLength(11));
      expect(model.lines[1].start, 'First **new** line\n'.length);
      expect(_snapshot(model), _fresh(text));
    });
  });

  group('fence and table extents (Req 20, AC 13)', () {
    test('opening a fence re-parses the lines whose fence state changed and equals a fresh model', () {
      const before = 'top\nx\none **b**\ntwo [[Pear]]\nend';
      const after = 'top\n```\none **b**\ntwo [[Pear]]\nend';
      final model = LivePreviewModel();
      expect(_parse(model, before), 5);
      expect(model.tokens, hasLength(2));
      // The edited line, and the three lines now inside the fence.
      expect(_parse(model, after), 4);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.fenceOpen,
          PreviewLineKind.fenceInside,
          PreviewLineKind.fenceInside,
          PreviewLineKind.fenceInside,
        ],
      );
      expect(model.tokens, isEmpty);
      expect(_snapshot(model), _fresh(after));
    });

    test('closing a fence re-parses the lines whose fence state changed and equals a fresh model', () {
      const before = 'top\n```\none **b**\ntwo\nend [[Pear]]';
      const after = 'top\n```\none **b**\n```\nend [[Pear]]';
      final model = LivePreviewModel();
      expect(_parse(model, before), 5);
      expect(model.tokens, isEmpty);
      // The edited line, and the one line now after the fence.
      expect(_parse(model, after), 2);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.fenceOpen,
          PreviewLineKind.fenceInside,
          PreviewLineKind.fenceClose,
          PreviewLineKind.plain,
        ],
      );
      expect(model.tokens.single.kind, PreviewTokenKind.wikilink);
      expect(_snapshot(model), _fresh(after));
      // And back again: re-opening matches a fresh model too.
      _parse(model, before);
      expect(_snapshot(model), _fresh(before));
    });

    test('an edit that turns the next line into a table delimiter reclassifies the line above and equals a fresh model', () {
      const before = 'intro\n| Name | Qty |\n| --- x\n| Pear | 3 |\nend';
      const after = 'intro\n| Name | Qty |\n| --- | --- |\n| Pear | 3 |\nend';
      final model = LivePreviewModel();
      _parse(model, before);
      expect(model.lines[1].kind, isNot(PreviewLineKind.tableHeader));
      _parse(model, after);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.tableHeader,
          PreviewLineKind.tableDelimiter,
          PreviewLineKind.tableBody,
          PreviewLineKind.plain,
        ],
      );
      expect(_snapshot(model), _fresh(after));
      _parse(model, before);
      expect(model.lines[1].kind, isNot(PreviewLineKind.tableHeader));
      expect(_snapshot(model), _fresh(before));
    });

    test('a wholesale refill equals a fresh model of the new text', () {
      final model = LivePreviewModel();
      _parse(model, _tenLines);
      const refill =
          '# Other note\n'
          '```\n'
          'code [[Not]]\n'
          '```\n'
          '- [ ] task **b** #work\n'
          '![[2026-11-30#^abc12]]';
      _parse(model, refill);
      expect(model.text, refill);
      expect(model.lines, hasLength(6));
      expect(model.lines[5].kind, PreviewLineKind.transclusionLine);
      expect(_snapshot(model), _fresh(refill));
      _parse(model, _tenLines);
      expect(model.lines, hasLength(10));
      expect(_snapshot(model), _fresh(_tenLines));
    });
  });
}
