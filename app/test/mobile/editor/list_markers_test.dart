// WI #303: the pure list-marker model of the mobile live-preview editor
// (Spec #299 Req 11; rulings D6, D8, D13; lead ruling 2026-12-02: `1) x` is
// no item).
//
// Cases are written as marked text: `|` marks a caret, or a selection's
// extent when `^` marks its base. Every marked string of one case holds the
// same text once the marks are removed.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/row_edits.dart';
import 'package:open_memex_app/src/mobile/editor/list_markers.dart';

/// The text of [marked] without its marks, and the selection they mark.
(String, SegmentSelection) _parse(String marked) {
  final extent = marked.indexOf('|');
  expect(extent, isNot(-1), reason: 'case $marked has no caret');
  expect(marked.indexOf('|', extent + 1), -1, reason: 'case $marked has two');
  final base = marked.indexOf('^');
  if (base < 0) {
    return (marked.replaceFirst('|', ''), SegmentSelection.collapsed(extent));
  }
  expect(marked.indexOf('^', base + 1), -1, reason: 'case $marked has two ^');
  final text = marked.replaceFirst('|', '').replaceFirst('^', '');
  return (
    text,
    SegmentSelection(
      baseOffset: base < extent ? base : base - 1,
      extentOffset: extent < base ? extent : extent - 1,
    ),
  );
}

/// Asserts that clamping [next] after [old] gives [want] (all marked).
void _expectClamp(
  String old,
  String next,
  String want, {
  bool composing = false,
}) {
  final (text, oldSel) = _parse(old);
  final (nextText, nextSel) = _parse(next);
  final (wantText, wantSel) = _parse(want);
  expect(nextText, text, reason: 'case texts differ: $old / $next');
  expect(wantText, text, reason: 'case texts differ: $old / $want');
  expect(
    clampSelection(text, oldSel, nextSel, composing: composing),
    wantSel,
    reason: 'old $old, next $next',
  );
}

/// A field value without a composing range.
const _noComposing = SegmentSelection.collapsed(-1);

MarkerFieldValue _value(
  String marked, {
  SegmentSelection composing = _noComposing,
}) {
  final (text, selection) = _parse(marked);
  return (text: text, selection: selection, composing: composing);
}

/// The fields of [m] as a record (structural equality, readable failures).
(int, int, int, ListMarkerKind, String?, int) _fields(ListMarker m) =>
    (m.start, m.end, m.textStart, m.kind, m.number, m.indent);

List<(int, int, int, ListMarkerKind, String?, int)> _markers(String text) => [
  for (final m in listMarkers(text)) _fields(m),
];

/// The desktop's Backspace-at-start edit for the item row whose text starts
/// at [caret] in [text] (the result markerBackspace must equal).
SegmentEdit _desktopBackspace(String text, int caret) {
  final rows = splitRows(text, atSegmentStart: true);
  final row = rows.indexWhere((r) => r.isItem && r.textStart == caret);
  expect(row, isNot(-1), reason: 'no item row starts its text at $caret');
  return backspaceAtStart(text, rows, row)!;
}

/// Asserts that markerBackspace([old], [next]) is the desktop edit on the
/// old text and that applying it gives [want] (marked).
void _expectMarkerBackspace(String old, String next, String want) {
  final oldValue = _value(old);
  final edit = markerBackspace(oldValue, _value(next));
  expect(edit, isNotNull, reason: 'old $old, next $next');
  expect(
    edit,
    _desktopBackspace(oldValue.text, oldValue.selection.extentOffset),
  );
  final (wantText, wantSel) = _parse(want);
  expect(edit!.apply(oldValue.text), wantText);
  expect(edit.selection, wantSel);
}

const _b = ListMarkerKind.bullet;
const _n = ListMarkerKind.numbered;
const _todo = ListMarkerKind.taskUnchecked;
const _done = ListMarkerKind.taskChecked;
const _q = ListMarkerKind.quote;

void main() {
  group('purity (D13)', () {
    test('list_markers imports nothing from package flutter or dart ui', () {
      // `flutter test` runs with the package root (`app/`) as cwd.
      const path = 'lib/src/mobile/editor/list_markers.dart';
      final source = File(path).readAsStringSync();
      expect(source, contains('markerBackspace'), reason: '$path was read');
      final imports = [
        for (final line in const LineSplitter().convert(source))
          if (RegExp(r'^\s*(import|export|part)\s').hasMatch(line)) line,
      ];
      expect(imports, isNotEmpty, reason: 'the purity scan saw no imports');
      for (final line in imports) {
        expect(line, isNot(contains('package:flutter')), reason: line);
        expect(line, isNot(contains('dart:ui')), reason: line);
      }
    });
  });

  group('markers', () {
    test('listMarkers finds bullet numbered task and quote markers', () {
      expect(_markers('- a'), [(0, 2, 2, _b, null, 0)]);
      expect(_markers('* a'), [(0, 2, 2, _b, null, 0)]);
      expect(_markers('+ a'), [(0, 2, 2, _b, null, 0)]);
      expect(_markers('1. a'), [(0, 3, 3, _n, '1', 0)]);
      expect(_markers('007. a'), [(0, 5, 5, _n, '007', 0)]);
      expect(_markers('- [ ] a'), [(0, 6, 6, _todo, null, 0)]);
      expect(_markers('- [x] a'), [(0, 6, 6, _done, null, 0)]);
      expect(_markers('* [X] a'), [(0, 6, 6, _done, null, 0)]);
      expect(_markers('+ [ ] a'), [(0, 6, 6, _todo, null, 0)]);
      expect(_markers('> a'), [(0, 2, 2, _q, null, 0)]);
    });

    test('listMarkers finds markers that end the line', () {
      // An empty bullet keeps its space; a bare `>` and a bare task box
      // have no separator, so their text starts at the line end.
      expect(_markers('- '), [(0, 2, 2, _b, null, 0)]);
      expect(_markers('>'), [(0, 1, 1, _q, null, 0)]);
      expect(_markers('- [x]'), [(0, 5, 5, _done, null, 0)]);
    });

    test('listMarkers counts space and tab indentation as the level', () {
      expect(_markers('  - a'), [(0, 4, 4, _b, null, 2)]);
      expect(_markers('\t- a'), [(0, 3, 3, _b, null, 4)]);
      expect(_markers(' \t1. a'), [(0, 5, 5, _n, '1', 5)]);
      expect(_markers('    - [ ] a'), [(0, 10, 10, _todo, null, 4)]);
    });

    test('listMarkers finds every line of nested lists in line order', () {
      const text = 'Intro\n- a\n  - b\n\t\t* c\n3. d\n> e\nend';
      expect(_markers(text), [
        (6, 8, 8, _b, null, 0),
        (10, 14, 14, _b, null, 2),
        (16, 20, 20, _b, null, 8),
        (22, 25, 25, _n, '3', 0),
        (27, 29, 29, _q, null, 0),
      ]);
    });

    test('listMarkers finds no item in plain lines headings and fences', () {
      // Control: the item next to them is found.
      expect(_markers('1) x\n- a'), [(5, 7, 7, _b, null, 0)]);
      for (final text in const [
        '1) x',
        '-text',
        '#tag',
        '1.5',
        '# Heading',
        '## - a',
        '',
        '   ',
        'plain words',
        '---',
        '```\n- a\n> b\n```',
        '1.x',
        '-[ ] a',
      ]) {
        expect(_markers(text), isEmpty, reason: text);
      }
    });

    test('listMarkers marks the same lines as splitRows item rows', () {
      // D13: never fork the list rules.
      const text =
          '# Title\n- a\n  * b\n\t+ [ ] c\n1) no\n12. d\n> e\n'
          '```\n- f\n```\n-g\n  - [X] h\r\n> \r\nlast';
      final rows = [
        for (final r in splitRows(text, atSegmentStart: true))
          if (r.isItem) (r.start, r.textStart, r.indent),
      ];
      final markers = [
        for (final m in listMarkers(text)) (m.start, m.textStart, m.indent),
      ];
      expect(rows, hasLength(7));
      expect(markers, rows);
      for (final m in listMarkers(text)) {
        expect(m.end, m.textStart, reason: 'marker at ${m.start}');
      }
    });

    test('listMarkers is right with CRLF line ends', () {
      const text = '- a\r\n  - b\r\n> c\r\n1. d';
      expect(_markers(text), [
        (0, 2, 2, _b, null, 0),
        (5, 9, 9, _b, null, 2),
        (12, 14, 14, _q, null, 0),
        (17, 20, 20, _n, '1', 0),
      ]);
    });
  });

  group('caret clamp: collapsed', () {
    test('clampSelection moves a caret inside a marker to the text start', () {
      _expectClamp('x\n- a|', 'x\n-| a', 'x\n- |a');
      _expectClamp('x|\n  - [ ] a', 'x\n  - [| ] a', 'x\n  - [ ] |a');
      _expectClamp('x|\n12. a', 'x\n12|. a', 'x\n12. |a');
      _expectClamp('x|\n> a', 'x\n>| a', 'x\n> |a');
      // One before the text start, the last unit of the marker.
      _expectClamp('x|\n- [x] a', 'x\n- [x]| a', 'x\n- [x] |a');
      _expectClamp('|- a', '-| a', '- |a');
    });

    test(
      'clampSelection moves a caret at an item line start to the text start',
      () {
        _expectClamp('x\n- a|', 'x\n|- a', 'x\n- |a');
        _expectClamp('|x\n\t- a', 'x\n|\t- a', 'x\n\t- |a');
        _expectClamp('- a|', '|- a', '- |a');
      },
    );

    test('clampSelection leaves a caret at the text start or in the text', () {
      // Control: one unit earlier is inside the marker.
      _expectClamp('x|\n- ab', 'x\n-| ab', 'x\n- |ab');
      _expectClamp('x|\n- a', 'x\n- |a', 'x\n- |a');
      _expectClamp('x|\n- ab', 'x\n- a|b', 'x\n- a|b');
      _expectClamp('x|\n- ab', 'x\n- ab|', 'x\n- ab|');
      _expectClamp('x\n|- ab', 'x\n- ab|', 'x\n- ab|');
    });

    test(
      'clampSelection leaves a caret at the end of the line above an item',
      () {
        // Control: one unit later is the item line start.
        _expectClamp('|x\n- a', 'x\n|- a', 'x\n- |a');
        _expectClamp('|x\n- a', 'x|\n- a', 'x|\n- a');
        _expectClamp('|- a\n- b', '- a|\n- b', '- a|\n- b');
      },
    );

    test('clampSelection moves a caret left from the text start to the end of the line above', () {
      _expectClamp('x\n- |a', 'x\n-| a', 'x|\n- a');
      _expectClamp('- a\n  - |b', '- a\n  -| b', '- a|\n  - b');
      _expectClamp('x\n\n> |a', 'x\n\n>| a', 'x\n|\n> a');
      _expectClamp('x\n1. |a', 'x\n1.| a', 'x|\n1. a');
      // An item with empty text above: its line ends at its text start.
      _expectClamp('- \n- |b', '- \n-| b', '- |\n- b');
    });

    test('clampSelection moves a caret left from the text start to a blank first line', () {
      // The line above is the empty first line of the text.
      _expectClamp('\n- |a', '\n-| a', '|\n- a');
      _expectClamp('\r\n- |a', '\r\n-| a', '|\r\n- a');
    });

    test('clampSelection treats a tap on its own items marker as a tap', () {
      // The old caret is at this item's text start; a tap lands anywhere in
      // its marker but one unit before the text start, and goes to the text
      // start (Req 11), not to the line above.
      _expectClamp('x\n- |a', 'x\n|- a', 'x\n- |a');
      _expectClamp('x\n  - |a', 'x\n | - a', 'x\n  - |a');
      _expectClamp('x\n  - |a', 'x\n|  - a', 'x\n  - |a');
      _expectClamp('x\n\t- |a', 'x\n\t|- a', 'x\n\t- |a');
      _expectClamp('x\n- [ ] |a', 'x\n- [ |] a', 'x\n- [ ] |a');
      _expectClamp('x\n- [ ] |a', 'x\n|- [ ] a', 'x\n- [ ] |a');
      _expectClamp('x\n12. |a', 'x\n12|. a', 'x\n12. |a');
      _expectClamp('x\n> |a', 'x\n|> a', 'x\n> |a');
      _expectClamp('- |a', '|- a', '- |a');
      // Control: one unit before the text start is a left arrow.
      _expectClamp('x\n- [ ] |a', 'x\n- [ ]| a', 'x|\n- [ ] a');
    });

    test('clampSelection treats a caret leaving a range as a tap', () {
      // The old selection is a range ending at the text start, not a caret.
      _expectClamp('x\n^- |a', 'x\n-| a', 'x\n- |a');
      _expectClamp('x\n- |a^', 'x\n-| a', 'x\n- |a');
    });

    test('clampSelection keeps the caret at the text start moving left on the first line', () {
      _expectClamp('- |a', '-| a', '- |a');
      _expectClamp('  - [ ] |a\nx', '  - [ ]| a\nx', '  - [ ] |a\nx');
    });

    test(
      'clampSelection treats a caret entering another items marker as a tap',
      () {
        // The old caret is at the first item's text start, not this one's.
        _expectClamp('- |a\n- b', '- a\n-| b', '- a\n- |b');
        _expectClamp('x\n- a\n- |b', 'x\n-| a\n- b', 'x\n- |a\n- b');
      },
    );

    test('clampSelection moves a caret right from the end of the line above to the text start', () {
      _expectClamp('x|\n- a', 'x\n|- a', 'x\n- |a');
      _expectClamp('- a|\n  - b', '- a\n|  - b', '- a\n  - |b');
      _expectClamp('x|\n- [ ] a', 'x\n|- [ ] a', 'x\n- [ ] |a');
    });
  });

  group('caret clamp: ranges', () {
    test('clampSelection moves a range start edge inside a marker to the line start', () {
      _expectClamp('x|\n- a\nb', 'x\n-^ a\nb|', 'x\n^- a\nb|');
      _expectClamp('x|\n  - [ ] a', 'x\n  - [^ ] a|', 'x\n^  - [ ] a|');
      // A backward selection: its extent is the start edge.
      _expectClamp('x|\n- a\nb', 'x\n-| a\nb^', 'x\n|- a\nb^');
    });

    test(
      'clampSelection moves a range end edge inside a marker to the text start',
      () {
        _expectClamp('x|\n- a', '^x\n-| a', '^x\n- |a');
        _expectClamp('x|\n1. a', 'x^\n1|. a', 'x^\n1. |a');
        // A backward selection: its base is the end edge.
        _expectClamp('x|\n- a', '|x\n-^ a', '|x\n- ^a');
      },
    );

    test('clampSelection moves both edges of a range inside markers', () {
      _expectClamp('z|\n- a\n- b', 'z\n-^ a\n-| b', 'z\n^- a\n- |b');
      _expectClamp('z|\n- a', 'z\n-^ |a', 'z\n^- |a');
    });

    test('clampSelection leaves range edges at a line start or text start', () {
      // Control: an edge one unit inside the marker moves.
      _expectClamp('x|\n- a\nb', 'x\n-^ a\nb|', 'x\n^- a\nb|');
      _expectClamp('x|\n- a\nb', 'x\n^- a\nb|', 'x\n^- a\nb|');
      _expectClamp('x|\n- a\nb', 'x\n- ^a\nb|', 'x\n- ^a\nb|');
      _expectClamp('x|\n- a', '^x\n- |a', '^x\n- |a');
    });
  });

  group('caret clamp: range edge at an item line start', () {
    test('clampSelection leaves a range end edge at an item line start', () {
      // Control: an end edge one unit inside the marker moves.
      _expectClamp('x|\n- a', '^x\n-| a', '^x\n- |a');
      _expectClamp('x|\n- a', '^x\n|- a', '^x\n|- a');
      _expectClamp('x|\n- a\n- b', '^x\n- a\n|- b', '^x\n- a\n|- b');
      _expectClamp('x|\n  - a', '^x\n|  - a', '^x\n|  - a');
      // A backward selection: its base is the end edge.
      _expectClamp('x|\n- a', '|x\n^- a', '|x\n^- a');
      _expectClamp('x|\r\n- a', '^x\r\n|- a', '^x\r\n|- a');
    });
  });

  group('caret clamp: unchanged', () {
    test(
      'clampSelection returns a selection outside every marker unchanged',
      () {
        // Control: the same caret in an item's marker moves.
        _expectClamp('|- x', '-| x', '- |x');
        _expectClamp('|x', 'x|', 'x|');
        _expectClamp('|1) x', '1|) x', '1|) x');
        _expectClamp('|# Heading', '#| Heading', '#| Heading');
        _expectClamp('|-text', '-|text', '-|text');
        _expectClamp('|```\n- a\n```', '```\n-| a\n```', '```\n-| a\n```');
        _expectClamp('|x\n- ab\ny', 'x\n- ^ab\ny|', 'x\n- ^ab\ny|');
        _expectClamp('|x y', '^x |y', '^x |y');
      },
    );

    test('clampSelection returns any selection while composing unchanged', () {
      // Control: without composing the same caret moves.
      _expectClamp('x\n- a|', 'x\n-| a', 'x\n- |a');
      _expectClamp('x\n- a|', 'x\n-| a', 'x\n-| a', composing: true);
      _expectClamp('x\n- a|', 'x\n|- a', 'x\n|- a', composing: true);
      _expectClamp('x\n- |a', 'x\n-| a', 'x\n-| a', composing: true);
      _expectClamp('x|\n- a', 'x\n-^ |a', 'x\n-^ |a', composing: true);
    });
  });

  group('marker Backspace', () {
    test('markerBackspace at the text start of each item kind is the desktop backspaceAtStart', () {
      _expectMarkerBackspace('- |a', '-|a', '|a');
      _expectMarkerBackspace('* |a', '*|a', '|a');
      _expectMarkerBackspace('+ |a', '+|a', '|a');
      _expectMarkerBackspace('12. |a', '12.|a', '|a');
      _expectMarkerBackspace('- [ ] |a', '- [ ]|a', '|a');
      _expectMarkerBackspace('- [x] |a', '- [x]|a', '|a');
      _expectMarkerBackspace('* [X] |a', '* [X]|a', '|a');
      _expectMarkerBackspace('> |a', '>|a', '|a');
    });

    test('markerBackspace removes the indentation of a nested item', () {
      _expectMarkerBackspace('- a\n  - |b\nc', '- a\n  -|b\nc', '- a\n|b\nc');
      _expectMarkerBackspace('- a\n\t1. |b', '- a\n\t1.|b', '- a\n|b');
      _expectMarkerBackspace(
        'x\n    - [ ] |b c',
        'x\n    - [ ]|b c',
        'x\n|b c',
      );
    });

    test('markerBackspace removes the marker of an item without text', () {
      _expectMarkerBackspace('- a\n- |', '- a\n-|', '- a\n|');
      _expectMarkerBackspace('x\n>|', 'x\n|', 'x\n|');
      _expectMarkerBackspace('x\n- [x]|\ny', 'x\n- [x|\ny', 'x\n|\ny');
    });

    test('markerBackspace accepts a collapsed composing range', () {
      final old = _value(
        '- |a',
        composing: const SegmentSelection.collapsed(2),
      );
      final next = _value(
        '-|a',
        composing: const SegmentSelection.collapsed(1),
      );
      expect(markerBackspace(old, next), _desktopBackspace('- a', 2));
    });

    test('markerBackspace returns null for a Backspace anywhere else', () {
      // Control: the qualifying Backspace next to these cases.
      _expectMarkerBackspace('- |ab', '-|ab', '|ab');
      for (final (old, next) in const [
        // In the item's text, one past its start.
        ('- a|b', '- |b'),
        ('- ab|', '- a|'),
        // Inside the marker.
        ('-| a', '| a'),
        ('- [| ] a', '- | ] a'),
        // At the start of a plain line, a heading and a `1)` line.
        ('x\n|y', 'x|y'),
        ('# |a', '#|a'),
        ('1) |x', '1)|x'),
        // At the start of an item line (joining it onto the line above).
        ('x\n|- a', 'x|- a'),
        // In a fence.
        ('```\n- |a\n```', '```\n-|a\n```'),
      ]) {
        expect(markerBackspace(_value(old), _value(next)), isNull, reason: old);
      }
    });

    test('markerBackspace returns null for a deletion of more than one code unit', () {
      // Control: the qualifying Backspace next to these cases.
      _expectMarkerBackspace('x\n- |a', 'x\n-|a', 'x\n|a');
      for (final (old, next) in const [
        ('x\n- |a', 'x\n|a'),
        ('x\n- |a', 'x|a'),
        ('- [ ] |a', '- [|a'),
        // A selected range deleted (the collapsed-selection guards are pinned
        // by the range selection test).
        ('- ^a|b', '- |b'),
        ('-^ a|', '-|'),
        // A forward delete at the text start (the caret guard is pinned by the
        // forward delete of the separator test).
        ('- |ab', '- |b'),
      ]) {
        expect(markerBackspace(_value(old), _value(next)), isNull, reason: old);
      }
    });

    test('markerBackspace returns null for an insertion or a selection-only update', () {
      // Control: the qualifying Backspace next to these cases.
      _expectMarkerBackspace('- |a', '-|a', '|a');
      for (final (old, next) in const [
        ('- |a', '- x|a'),
        ('- |a', '- |a'),
        ('- |a', '-| a'),
        ('- |a', '- a|'),
        // A replacement of the unit before the caret.
        ('- |a', '-x|a'),
      ]) {
        expect(markerBackspace(_value(old), _value(next)), isNull, reason: old);
      }
    });

    test(
      'markerBackspace returns null for a forward delete of the separator',
      () {
        // An item whose text starts with a space: a Backspace and a forward
        // delete at the text start give the same text; only the caret differs.
        _expectMarkerBackspace('- | a', '-| a', '| a');
        _expectMarkerBackspace('- [ ] | a', '- [ ]| a', '| a');
        for (final (old, next) in const [
          ('- | a', '- |a'),
          ('- [ ] | a', '- [ ] |a'),
          ('x\n> | a', 'x\n> |a'),
        ]) {
          expect(
            markerBackspace(_value(old), _value(next)),
            isNull,
            reason: old,
          );
        }
      },
    );

    test(
      'markerBackspace returns null for a range selection on either value',
      () {
        // Control: the qualifying Backspace on the same text.
        _expectMarkerBackspace('- |a', '-|a', '|a');
        // The old selection is a range whose extent is the item's text start.
        expect(markerBackspace(_value('-^ |a'), _value('-|a')), isNull);
        // The new selection is a range ending one unit before the caret.
        expect(markerBackspace(_value('- |a'), _value('^-|a')), isNull);
      },
    );

    test(
      'markerBackspace returns null for a caret before the old text start',
      () {
        const old = (
          text: '- a',
          selection: SegmentSelection.collapsed(0),
          composing: _noComposing,
        );
        const next = (
          text: '-a',
          selection: SegmentSelection.collapsed(-1),
          composing: _noComposing,
        );
        expect(markerBackspace(old, next), isNull);
      },
    );

    test('markerBackspace returns null for a caret outside the old text', () {
      // A stale selection past the end of the old text is no Backspace.
      const old = (
        text: 'ab',
        selection: SegmentSelection.collapsed(5),
        composing: _noComposing,
      );
      const next = (
        text: 'a',
        selection: SegmentSelection.collapsed(4),
        composing: _noComposing,
      );
      expect(markerBackspace(old, next), isNull);
    });

    test('markerBackspace returns null for a Return already continued by returnEdit', () {
      // Control: the qualifying Backspace on the same empty item.
      _expectMarkerBackspace('- a\n- |', '- a\n-|', '- a\n|');
      for (final (old, next) in const [
        // Return after an item's text, continued with a new marker.
        ('- a|', '- a\n- |'),
        // Return at an item's text start, split and continued.
        ('- |a', '- \n- |a'),
        // Return on an empty item: returnEdit removes its marker.
        ('- a\n- |', '- a\n|'),
        ('- a\n  - [ ] |', '- a\n|'),
        // A plain Return at an item's text start.
        ('- |a', '- \n|a'),
      ]) {
        expect(markerBackspace(_value(old), _value(next)), isNull, reason: old);
      }
    });

    test('markerBackspace returns null when either value is composing', () {
      final old = _value('x\n- |a');
      final next = _value('x\n-|a');
      expect(markerBackspace(old, next), isNotNull, reason: 'the base case');
      const range = SegmentSelection(baseOffset: 2, extentOffset: 4);
      expect(
        markerBackspace((
          text: old.text,
          selection: old.selection,
          composing: range,
        ), next),
        isNull,
      );
      expect(
        markerBackspace(old, (
          text: next.text,
          selection: next.selection,
          composing: const SegmentSelection(baseOffset: 2, extentOffset: 3),
        )),
        isNull,
      );
    });
  });

  group('marker Backspace then clamp (D6, D8)', () {
    test('clampSelection keeps the caret of a marker Backspace on an item that starts with a marker', () {
      // The controller clamps the new value after the formatter chain:
      // the old caret (an offset in the old text) can equal the new text
      // start by accident; the caret must stay at the new item's text start.
      for (final (old, next, want) in const [
        ('x\n> |> x', 'x\n>|> x', 'x\n> |x'),
        ('x\n> |- x', 'x\n>|- x', 'x\n- |x'),
        ('x\n- |- x', 'x\n-|- x', 'x\n- |x'),
        ('x\n- [ ] |- x', 'x\n- [ ]|- x', 'x\n- |x'),
        ('x\n  - |- x', 'x\n  -|- x', 'x\n- |x'),
        // The first line has no line above.
        ('> |> x', '>|> x', '> |x'),
      ]) {
        final oldValue = _value(old);
        final edit = markerBackspace(oldValue, _value(next));
        expect(edit, isNotNull, reason: old);
        final text = edit!.apply(oldValue.text);
        final (wantText, wantSel) = _parse(want);
        expect(text, wantText, reason: old);
        expect(
          clampSelection(
            text,
            oldValue.selection,
            edit.selection!,
            composing: false,
          ),
          wantSel,
          reason: old,
        );
      }
    });
  });

  group('CRLF', () {
    test('clampSelection is right with CRLF line ends', () {
      _expectClamp('x|\r\n- a', 'x\r\n-| a', 'x\r\n- |a');
      _expectClamp('x|\r\n- a', 'x\r\n|- a', 'x\r\n- |a');
      // Moving left lands before the `\r`, at the line above's end.
      _expectClamp('x\r\n- |a', 'x\r\n-| a', 'x|\r\n- a');
      _expectClamp(
        '- a\r\n  - |b\r\n',
        '- a\r\n  -| b\r\n',
        '- a|\r\n  - b\r\n',
      );
      // Inside the terminator is no marker.
      _expectClamp('|x\r\n- a', 'x\r|\n- a', 'x\r|\n- a');
      _expectClamp('x|\r\n- a\r\nb', 'x\r\n-^ a\r\nb|', 'x\r\n^- a\r\nb|');
      _expectClamp('x|\r\n- a', '^x\r\n-| a', '^x\r\n- |a');
    });

    test('markerBackspace is right with CRLF line ends', () {
      _expectMarkerBackspace(
        '- a\r\n- |b\r\nc',
        '- a\r\n-|b\r\nc',
        '- a\r\n|b\r\nc',
      );
      _expectMarkerBackspace('x\r\n> |b', 'x\r\n>|b', 'x\r\n|b');
      expect(markerBackspace(_value('x\r\n|- b'), _value('x\r|- b')), isNull);
      expect(markerBackspace(_value('- a\r\n- |'), _value('- a\r\n|')), isNull);
    });
  });
}
