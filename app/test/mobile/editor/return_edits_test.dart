// WI #297 (Spec #296 Req 1-7, L5, rulings D0, D1): `returnEdit`, the pure
// function behind Return in the mobile editor. It decides whether a platform
// text update is a Return (Req 4-5) and, when it is, gives desktop
// `sourceEnter`'s continuation (row_edits.dart, reused unchanged).
//
// Cases are written with `|` marking the caret (two `|` mark a selection,
// from the first to the second). A plain Return replaces the old selection
// with one `\n` and puts the caret after it, as iOS sends it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/row_edits.dart';
import 'package:open_memex_app/src/mobile/editor/return_edits.dart';

/// The text of [marked] without its `|`s, and the selection they mark
/// (backward, base after extent, when [backward]).
(String, SegmentSelection) _wi297Parse(String marked, {bool backward = false}) {
  final first = marked.indexOf('|');
  expect(first, isNot(-1), reason: 'case $marked has no caret');
  final second = marked.indexOf('|', first + 1);
  final text = marked.replaceAll('|', '');
  if (second == -1) return (text, SegmentSelection.collapsed(first));
  expect(marked.indexOf('|', second + 1), -1, reason: '$marked: 3 carets');
  final end = second - 1;
  return (
    text,
    backward
        ? SegmentSelection(baseOffset: end, extentOffset: first)
        : SegmentSelection(baseOffset: first, extentOffset: end),
  );
}

/// [text] with a `|` at [selection]'s caret (or around its range).
String _wi297Mark(String text, SegmentSelection selection) {
  if (selection.isCollapsed) {
    return text.replaceRange(selection.start, selection.start, '|');
  }
  return text
      .replaceRange(selection.end, selection.end, '|')
      .replaceRange(selection.start, selection.start, '|');
}

/// [result] marked, or `null` when [returnEdit] gave none.
String? _wi297Shown(ReturnEditResult? result) =>
    result == null ? null : _wi297Mark(result.text, result.selection);

/// [returnEdit] for the update from [before] to [after], both marked.
ReturnEditResult? _wi297Update(
  String before,
  String after, {
  bool composing = false,
  bool backward = false,
}) {
  final (oldText, oldSelection) = _wi297Parse(before, backward: backward);
  final (newText, newSelection) = _wi297Parse(after);
  return returnEdit(
    oldText: oldText,
    oldSelection: oldSelection,
    newText: newText,
    newSelection: newSelection,
    composing: composing,
  );
}

/// [returnEdit] for a plain Return in [before]: its selection replaced by
/// one `\n`, the caret after it, no composing range.
ReturnEditResult? _wi297Return(String before, {bool backward = false}) {
  final (text, selection) = _wi297Parse(before, backward: backward);
  return returnEdit(
    oldText: text,
    oldSelection: selection,
    newText: text.replaceRange(selection.start, selection.end, '\n'),
    newSelection: SegmentSelection.collapsed(selection.start + 1),
    composing: false,
  );
}

/// A plain Return in [before] gives [after] (marked).
void _wi297ExpectReturn(String before, String after, {bool backward = false}) {
  expect(
    _wi297Shown(_wi297Return(before, backward: backward)),
    after,
    reason: 'Return in $before (backward: $backward)',
  );
}

/// A plain Return in [before] gives what `sourceEnter` gives on the old
/// text and selection: null when it returns null, else its text and
/// selection.
void _wi297ExpectSourceEnter(String before, {bool backward = false}) {
  final (text, selection) = _wi297Parse(before, backward: backward);
  final edit = sourceEnter(text, selection);
  final want = edit == null
      ? null
      : _wi297Mark(edit.apply(text), edit.selection!);
  expect(
    _wi297Shown(_wi297Return(before, backward: backward)),
    want,
    reason: 'Return in $before (backward: $backward)',
  );
}

/// The plain-Return cases of ACs 1-7: collapsed carets and selections.
const _wi297PlainCases = [
  // AC1 bullets.
  '- a|',
  '* a|',
  '+ a|',
  '  + a|',
  '\t- a|',
  'x\n- a|\ny',
  // AC2 numbered.
  '1. a|',
  '9. x|',
  '07. a|',
  '  9. x|',
  '1. a|\n2. b',
  // AC3 tasks.
  '- [ ] a|',
  '- [x] a|',
  '* [X] a|',
  '  + [x] a|',
  // AC4 mid-item.
  '- a|b',
  '1. ab|cd\n2. e',
  '* [x] a|b',
  // AC5 marker only.
  '- |',
  '3. |',
  '    - [ ] |',
  '- a\n- |\n- b',
  '3. |\r\nz',
  // AC6 plain newline.
  '|- a',
  '-| a',
  '  |- a',
  '> q|',
  'plain|',
  '# H|',
  '1) x|',
  '|',
  '```\n- a|\n```',
  '---\n- a|\n---\nbody',
  // AC7 selections.
  '- a|bc|d',
  '- a|b\n- c|d',
  '1. x|yz|',
  '- a|\nx|',
  'a|b\n- c|d',
  // AC8 CRLF.
  '- a|\r\nb',
  '1. a|b\r\n2. c',
  // UTF-16 code units.
  '- [ ] \u{1F600}|',
];

void main() {
  group('Return continues a list (Spec #296 Req 2)', () {
    test('returnEdit at the end of a bullet item starts a new item with the same indentation and marker', () {
      for (final (before, after) in const [
        ('- a|', '- a\n- |'),
        ('* a|', '* a\n* |'),
        ('+ a|', '+ a\n+ |'),
        ('  + a|', '  + a\n  + |'),
        ('\t- a|', '\t- a\n\t- |'),
        ('    * nested|', '    * nested\n    * |'),
        ('x\n- a|\ny', 'x\n- a\n- |\ny'),
      ]) {
        _wi297ExpectReturn(before, after);
      }
    });

    test('returnEdit at the end of a numbered item starts the next number zero padded to the digits written', () {
      for (final (before, after) in const [
        ('1. a|', '1. a\n2. |'),
        ('9. x|', '9. x\n10. |'),
        ('07. a|', '07. a\n08. |'),
        ('099. z|', '099. z\n100. |'),
        ('  9. x|', '  9. x\n  10. |'),
        // Later items keep their numbers.
        ('1. a|\n2. b', '1. a\n2. |\n2. b'),
      ]) {
        _wi297ExpectReturn(before, after);
      }
    });

    test('returnEdit at the end of a task starts an unchecked task with the same bullet and indentation', () {
      for (final (before, after) in const [
        ('- [ ] a|', '- [ ] a\n- [ ] |'),
        ('- [x] a|', '- [x] a\n- [ ] |'),
        ('* [X] a|', '* [X] a\n* [ ] |'),
        ('  + [x] a|', '  + [x] a\n  + [ ] |'),
        // UTF-16 code units: a surrogate pair before the caret.
        ('- [ ] \u{1F600}|', '- [ ] \u{1F600}\n- [ ] |'),
      ]) {
        _wi297ExpectReturn(before, after);
      }
    });

    test('returnEdit with the caret inside the item text splits the item at the caret', () {
      for (final (before, after) in const [
        ('- a|b', '- a\n- |b'),
        ('  - x|yz', '  - x\n  - |yz'),
        ('1. ab|cd\n2. e', '1. ab\n2. |cd\n2. e'),
        ('* [x] a|b', '* [x] a\n* [ ] |b'),
      ]) {
        _wi297ExpectReturn(before, after);
      }
    });

    test('returnEdit on an item holding only its marker removes the marker in place and adds no line', () {
      for (final (before, after) in const [
        ('- |', '|'),
        ('3. |', '|'),
        ('    - [ ] |', '|'),
        ('- a\n- |', '- a\n|'),
        ('- a\n- |\n- b', '- a\n|\n- b'),
        ('3. |\r\nz', '|\r\nz'),
      ]) {
        _wi297ExpectReturn(before, after);
      }
    });

    test('returnEdit gives a plain newline with the caret before the text on a quote in a fence in frontmatter or on a plain line', () {
      // Control: the same Return at the end of a list line continues.
      _wi297ExpectReturn('- a|', '- a\n- |');
      for (final before in const [
        // In or before the marker.
        '|- a',
        '-| a',
        '  |- a',
        '|1. a',
        '- [|x] a',
        // A quote, a heading, a plain line, a `)` number, an empty text.
        '> q|',
        '> |',
        'plain|',
        '# H|',
        '1) x|',
        '|',
        // Inside a code fence or frontmatter.
        '```\n- a|\n```',
        '```\n- a|',
        '---\n- a|\n---\nbody',
      ]) {
        expect(
          _wi297Return(before),
          isNull,
          reason: 'a plain newline in $before',
        );
      }
    });

    test('returnEdit over a selection gives the same text and caret as sourceEnter on the old text and selection', () {
      for (final (before, after) in const [
        ('- a|bc|d', '- a\n- |d'),
        ('- a|b\n- c|d', '- a\n- |d'),
        ('1. x|yz|', '1. x\n2. |'),
        ('- [x] a|b\n\nc|d', '- [x] a\n- [ ] |d'),
        // The selection starts at the line's end and takes the break.
        ('- a|\nx|', '- a\n- |'),
      ]) {
        _wi297ExpectReturn(before, after);
        _wi297ExpectReturn(before, after, backward: true);
        _wi297ExpectSourceEnter(before);
        _wi297ExpectSourceEnter(before, backward: true);
      }
      // Replacing leaves a line without a prefix: a plain newline.
      expect(_wi297Return('a|b\n- c|d'), isNull);
      _wi297ExpectSourceEnter('a|b\n- c|d');
    });
  });

  group('Return equals sourceEnter on the old value (Req 1, 4)', () {
    test(
      'for every plain Return returnEdit equals sourceEnter on the old value',
      () {
        var continued = 0;
        for (final before in _wi297PlainCases) {
          _wi297ExpectSourceEnter(before);
          final (text, selection) = _wi297Parse(before);
          if (sourceEnter(text, selection) != null) continued++;
        }
        expect(continued, greaterThan(20), reason: 'the table continues lists');
      },
    );

    test('returnEdit keeps the CRLF terminator on the line it creates', () {
      _wi297ExpectReturn('- a|\r\nb', '- a\r\n- |\r\nb');
      _wi297ExpectReturn('1. a|b\r\n2. c', '1. a\r\n2. |b\r\n2. c');
      _wi297ExpectReturn('- [ ] a|\r\n', '- [ ] a\r\n- [ ] |\r\n');
      // The last line has no terminator: its new line uses `\n`.
      _wi297ExpectReturn('x\r\n- a|', 'x\r\n- a\n- |');
    });
  });

  group('Detecting a Return (Req 4-5)', () {
    test('returnEdit continues after an autocorrect sent with the line break in one update or as two updates', () {
      // One update: the corrected word and the line break.
      expect(_wi297Shown(_wi297Update('- teh|', '- the\n|')), '- the\n- |');
      expect(
        _wi297Shown(_wi297Update('- [ ] by mlik|', '- [ ] by milk\n|')),
        '- [ ] by milk\n- [ ] |',
      );
      // A correction that shortens the word.
      expect(_wi297Shown(_wi297Update('- tthe|', '- the\n|')), '- the\n- |');
      // Mid-item: the text after the caret moves to the new item.
      expect(
        _wi297Shown(_wi297Update('1. teh| end', '1. the\n| end')),
        '1. the\n2. | end',
      );

      // Two updates: the correction alone is no Return; the line break
      // after it is a plain Return.
      expect(_wi297Update('- teh|', '- the|'), isNull);
      expect(_wi297Shown(_wi297Update('- the|', '- the\n|')), '- the\n- |');
    });

    test('returnEdit leaves a multi line paste a composing update a changed suffix and an update without a line break before the caret as sent', () {
      // Control: a plain Return at the end of a list line continues.
      expect(_wi297Shown(_wi297Update('- a|', '- a\n|')), '- a\n- |');

      // An active composing range.
      expect(_wi297Update('- a|', '- a\n|', composing: true), isNull);
      expect(
        _wi297Update('- teh|', '- the\n|', composing: true),
        isNull,
        reason: 'autocorrect with composing',
      );

      // Two or more line breaks written (a multi-line paste).
      for (final after in const ['- a\n\n|', '- a\nb\n|', '- a\n- b\n|']) {
        expect(_wi297Update('- a|', after), isNull, reason: after);
      }
      expect(
        _wi297Update('- a|bc|d', '- a\nx\n|d'),
        isNull,
        reason: 'a two line paste over a selection',
      );

      // Text after the caret changed.
      expect(_wi297Shown(_wi297Update('- a|b', '- a\n|b')), '- a\n- |b');
      expect(_wi297Update('- a|b', '- a\n|c'), isNull);
      expect(_wi297Update('- a|b', '- a\n|'), isNull);
      expect(_wi297Update('- a|b', '- a\n|bb'), isNull);

      // No line break just before the new caret.
      expect(_wi297Update('- a|', '- ab|'), isNull);
      expect(_wi297Update('- a|', '- a|\n'), isNull, reason: 'caret before');
      expect(
        _wi297Update('|- a|', '|'),
        isNull,
        reason: 'everything deleted: the caret at 0',
      );
      // The new selection isn't a caret.
      expect(
        returnEdit(
          oldText: '- a',
          oldSelection: const SegmentSelection.collapsed(3),
          newText: '- a\n',
          newSelection: const SegmentSelection(baseOffset: 3, extentOffset: 4),
          composing: false,
        ),
        isNull,
        reason: 'a selection over the line break',
      );
    });

    // Q1 (pending the lead's ruling): Req 4's rule read literally makes
    // Backspace right after a line break a Return. These pin the proposed
    // answer: an update that writes nothing before the new caret (it sits
    // at or before the old selection start and the text before it is
    // unchanged) is not a Return.
    test('returnEdit treats a deletion that leaves the caret after a line break as no Return', () {
      // Control: a Return after the same list line continues.
      expect(_wi297Shown(_wi297Update('- a|', '- a\n|')), '- a\n- |');

      // Backspace of a line's last character.
      expect(_wi297Update('- a\nb|', '- a\n|'), isNull);
      // Backspace of an empty line below a list item.
      expect(_wi297Update('- a\n\n|', '- a\n|'), isNull);
      // The selected text of a line deleted (Backspace or Cut).
      expect(_wi297Update('- a\n|bc|', '- a\n|'), isNull);
      // An update that changes no text.
      expect(_wi297Update('- a\n|', '- a\n|'), isNull);
      // Forward delete with the caret after a line break.
      expect(_wi297Update('- a\n|b', '- a\n|'), isNull);
    });
  });

  group('Detecting a Return, no written text and range writes (round 1)', () {
    test('returnEdit treats an update that changes no text as no Return even over a range', () {
      // Control: a Return that replaces a range with a line break continues.
      expect(_wi297Shown(_wi297Update('- a|\nx|', '- a\n|')), '- a\n- |');
      // A range ending after a line break collapses to its end, no text
      // written: not a Return.
      expect(_wi297Update('|- a\n|', '- a\n|'), isNull);
      expect(_wi297Update('- a|\n|x', '- a\n|x', backward: true), isNull);
    });

    test('returnEdit treats a two line paste over a range that matches the range as no Return', () {
      // The paste `\n- foo\n` over the selected `\n- foo`: two line breaks
      // written from the range start, so a paste.
      expect(_wi297Update('- a|\n- foo|', '- a\n- foo\n|'), isNull);
      expect(
        _wi297Update('- a|\n- foo|', '- a\n- foo\n|', backward: true),
        isNull,
      );
      // Control: one line break over the same range continues.
      expect(_wi297Shown(_wi297Update('- a|\n- foo|', '- a\n|')), '- a\n- |');
    });
  });

  group('Detecting a Return, whole line writes (round 2)', () {
    test('returnEdit leaves a whole line inserted at a line start after a task as sent', () {
      // Control: a Return at the end of the same task continues.
      expect(
        _wi297Shown(_wi297Update('- [ ] a|', '- [ ] a\n|')),
        '- [ ] a\n- [ ] |',
      );
      // The line written at the start of the empty line below it (the
      // mobile editor test rig types this way, as does a pasted line).
      expect(_wi297Update('- [ ] a\n|', '- [ ] a\n- [ ] b\n|'), isNull);
      // A line written at the start of a line with text after the caret.
      expect(
        _wi297Update('- [ ] a\n|- [ ] z', '- [ ] a\n- [ ] b\n|- [ ] z'),
        isNull,
      );
      // A whole line written after a line that ends in CRLF.
      expect(_wi297Update('- a\r\n|', '- a\r\n- b\n|'), isNull);
      // A numbered item pasted as a line.
      expect(_wi297Update('1. a\n|', '1. a\n2. b\n|'), isNull);
    });

    test('returnEdit leaves a two line paste at a line start as sent', () {
      expect(_wi297Update('- a\n|', '- a\n- b\n- c\n|'), isNull);
      expect(_wi297Update('- a\n|- z', '- a\n- b\n- c\n|- z'), isNull);
      // Two lines pasted over a selected line.
      expect(_wi297Update('- a\n|- x|\n', '- a\n- b\n- c\n|\n'), isNull);
      // A two line paste ending in a line break after a line end.
      expect(_wi297Update('- a|', '- a\n- b\n|'), isNull);
    });

    test('returnEdit leaves a write that starts at offset 0 as sent', () {
      // The first change is the very first character: no line has started.
      expect(_wi297Update('|', '- a\n|'), isNull);
      expect(_wi297Update('x|', '- a\n|'), isNull);
      expect(_wi297Update('- a|', '* a\n|'), isNull);
      // Control: a change after the first character continues.
      expect(_wi297Shown(_wi297Update('- a|', '- a\n|')), '- a\n- |');
      expect(_wi297Shown(_wi297Update('- ab|', '- ac\n|')), '- ac\n- |');
    });

    test('returnEdit continues a Return on an empty item and after an autocorrect on a later line', () {
      // The marker alone: the line started before the write.
      expect(_wi297Shown(_wi297Update('- a\n- |', '- a\n- \n|')), '- a\n|');
      // Autocorrect of the last word plus the break, on the second line.
      expect(
        _wi297Shown(_wi297Update('- a\n- teh|', '- a\n- the\n|')),
        '- a\n- the\n- |',
      );
      // Return on the second of two items in a nested list.
      expect(
        _wi297Shown(_wi297Update('- a\n  - b|', '- a\n  - b\n|')),
        '- a\n  - b\n  - |',
      );
    });
  });

  group('Detecting a Return, edges (D6 round)', () {
    test('returnEdit counts a carriage return written before the caret as a line break', () {
      // Control: one written line feed continues.
      expect(_wi297Shown(_wi297Update('- a|', '- a\n|')), '- a\n- |');
      // A paste of `\r\n` or a lone `\r` plus the break writes two breaks.
      expect(_wi297Update('- a|', '- a\r\n|'), isNull);
      expect(_wi297Update('- a|', '- a\r\r\n|'), isNull);
      expect(_wi297Update('- a|', '- a\n\r\n|'), isNull);
    });

    test('returnEdit leaves an update with a selection or a caret outside the text as sent', () {
      const oldText = '- a';
      const newText = '- a\n';
      ReturnEditResult? run(SegmentSelection old, SegmentSelection now) =>
          returnEdit(
            oldText: oldText,
            oldSelection: old,
            newText: newText,
            newSelection: now,
            composing: false,
          );
      // Control: the same texts with in-range carets continue.
      expect(
        _wi297Shown(
          run(SegmentSelection.collapsed(3), SegmentSelection.collapsed(4)),
        ),
        '- a\n- |',
      );
      // An unset old selection.
      expect(
        run(SegmentSelection.collapsed(-1), SegmentSelection.collapsed(4)),
        isNull,
      );
      // An old selection past the old text.
      expect(
        run(SegmentSelection.collapsed(5), SegmentSelection.collapsed(4)),
        isNull,
      );
      // A caret past the new text.
      expect(
        run(SegmentSelection.collapsed(3), SegmentSelection.collapsed(9)),
        isNull,
      );
      // A new selection that is a range, not a caret.
      expect(
        run(
          SegmentSelection.collapsed(3),
          const SegmentSelection(baseOffset: 3, extentOffset: 4),
        ),
        isNull,
      );
    });
  });

  group('Hygiene (AC15)', () {
    test('return_edits.dart imports no flutter library and takes its list rules from row_edits.dart', () {
      final source = File('lib/src/mobile/editor/return_edits.dart')
          .readAsStringSync();
      final code = source
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
          .replaceAll(RegExp(r'//[^\n]*'), '');
      final imports = [
        for (final m in RegExp(
          r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
          multiLine: true,
        ).allMatches(code))
          m.group(1)!,
      ];
      for (final uri in imports) {
        expect(uri, isNot(startsWith('package:flutter')), reason: uri);
        expect(uri, isNot(startsWith('package:material_ui')), reason: uri);
        expect(uri, isNot('dart:ui'), reason: uri);
        expect(uri, isNot(contains('widgets/editor/')), reason: uri);
      }
      expect(
        imports.where((u) => u.endsWith('editor/row_edits.dart')),
        hasLength(1),
        reason: 'sourceEnter is reused from row_edits.dart: $imports',
      );
      expect(code, contains('sourceEnter('));
    });
  });
}
