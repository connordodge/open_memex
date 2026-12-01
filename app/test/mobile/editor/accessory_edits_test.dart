// WI #262 (B5, ruling Q9): the accessory bar's pure list edits. Checklist
// and bullet act on the caret's line (each touched line for a selection): no
// marker inserts one after the indentation, the same marker (`- [ ] ` and
// `- [x] ` for checklist) is removed, a different list marker (bullet, task,
// numbered) is replaced, and the caret keeps its offset relative to the line
// text. Indent and outdent are exactly the desktop's Source-mode
// `indentListItems(source: true)`.
//
// Texts are written with markers: `|` is a caret, `«` the selection base and
// `»` its extent.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/list_indent.dart';
import 'package:open_memex_app/src/mobile/editor/accessory_edits.dart';

/// [marked] without its markers, and its selection.
(String, SegmentSelection) _parse(String marked) {
  final caret = marked.indexOf('|');
  if (caret >= 0) {
    return (marked.replaceFirst('|', ''), SegmentSelection.collapsed(caret));
  }
  final base = marked.indexOf('«');
  final plain = marked.replaceFirst('«', '');
  final extent = plain.indexOf('»');
  expect(base, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  expect(extent, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  return (
    plain.replaceFirst('»', ''),
    SegmentSelection(baseOffset: base, extentOffset: extent),
  );
}

/// [text] with [selection] written in as markers.
String _mark(String text, SegmentSelection selection) {
  if (selection.isCollapsed) {
    return text.replaceRange(selection.baseOffset, selection.baseOffset, '|');
  }
  final marks = [(selection.baseOffset, '«'), (selection.extentOffset, '»')]
    ..sort((a, b) => b.$1.compareTo(a.$1));
  var out = text;
  for (final (at, m) in marks) {
    out = out.replaceRange(at, at, m);
  }
  return out;
}

typedef _Edit = SegmentEdit? Function(String text, SegmentSelection selection);

/// [edit] applied to [before]: the text and selection after it, marked.
String _run(_Edit edit, String before) {
  final (text, selection) = _parse(before);
  final result = edit(text, selection);
  expect(result, isNotNull, reason: 'an edit for "$before"');
  final after = result!.apply(text);
  final sel = result.selection;
  expect(sel, isNotNull, reason: 'the edit carries the selection after it');
  return _mark(after, sel!);
}

void main() {
  group('AC8 checklist', () {
    for (final (name, before, after) in [
      (
        'checklist inserts the task marker after the indentation',
        '  Buy| flour',
        '  - [ ] Buy| flour',
      ),
      (
        'checklist removes an unchecked task marker',
        '- [ ] Buy| flour',
        'Buy| flour',
      ),
      (
        'checklist removes a checked task marker',
        '- [x] Buy| flour',
        'Buy| flour',
      ),
      (
        'checklist replaces a bullet marker',
        '- Buy| flour',
        '- [ ] Buy| flour',
      ),
      (
        'checklist replaces a numbered marker',
        '1. Buy| flour',
        '- [ ] Buy| flour',
      ),
      (
        'checklist replaces an indented bullet marker keeping the indentation',
        '  - Buy| flour',
        '  - [ ] Buy| flour',
      ),
      (
        'checklist on an empty line leaves the caret after the marker',
        '|',
        '- [ ] |',
      ),
      (
        'checklist changes only the caret line',
        'Feed the starter\n|Buy flour\nOrder bulbs',
        'Feed the starter\n- [ ] |Buy flour\nOrder bulbs',
      ),
      (
        'checklist on an empty line between lines changes only that line',
        'Feed the starter\n|\nOrder bulbs',
        'Feed the starter\n- [ ] |\nOrder bulbs',
      ),
    ]) {
      test(name, () => expect(_run(toggleChecklist, before), after));
    }

    test('checklist over a selection of two lines changes both', () {
      final (text, selection) = _parse('«Buy flour\nFeed starter»');
      final edit = toggleChecklist(text, selection);
      expect(edit, isNotNull);
      expect(edit!.apply(text), '- [ ] Buy flour\n- [ ] Feed starter');
    });

    test('checklist builds a run-time text and selection', () {
      final word = ['Buy', 'flour'].join(' ');
      final text = '- [ ] $word';
      final edit = toggleChecklist(
        text,
        SegmentSelection.collapsed(text.length),
      );
      expect(edit, isNotNull);
      expect(edit!.apply(text), word);
      expect(edit.selection, SegmentSelection.collapsed(word.length));
    });
  });

  group('AC9 bullet', () {
    for (final (name, before, after) in [
      ('bullet inserts the bullet marker', 'Buy| flour', '- Buy| flour'),
      (
        'bullet inserts the bullet marker after the indentation',
        '  Buy| flour',
        '  - Buy| flour',
      ),
      ('bullet removes a bullet marker', '- Buy| flour', 'Buy| flour'),
      (
        'bullet replaces an unchecked task marker',
        '- [ ] Buy| flour',
        '- Buy| flour',
      ),
      ('bullet replaces a numbered marker', '2. Buy| flour', '- Buy| flour'),
      ('bullet on an empty line leaves the caret after the marker', '|', '- |'),
      (
        'bullet changes only the caret line',
        'Feed the starter\nBuy| flour\nOrder bulbs',
        'Feed the starter\n- Buy| flour\nOrder bulbs',
      ),
    ]) {
      test(name, () => expect(_run(toggleBullet, before), after));
    }

    test('bullet over a selection of two lines changes both', () {
      final (text, selection) = _parse('«Buy flour\nFeed starter»');
      final edit = toggleBullet(text, selection);
      expect(edit, isNotNull);
      const after = '- Buy flour\n- Feed starter';
      expect(edit!.apply(text), after);
      final sel = edit.selection;
      expect(sel, isNotNull);
      expect(
        sel!.end,
        after.length,
        reason: 'the extent keeps its line offset',
      );
      expect(sel.start, lessThanOrEqualTo(2), reason: 'still from line one');
    });

    test('bullet over a selection of two bulleted lines removes both', () {
      final (text, selection) = _parse('«- Buy flour\n- Feed starter»');
      final edit = toggleBullet(text, selection);
      expect(edit, isNotNull);
      expect(edit!.apply(text), 'Buy flour\nFeed starter');
    });
  });

  group('AC10 indent and outdent', () {
    for (final (name, marked, outdent) in [
      (
        'indent on a list item is exactly the desktop source mode edit',
        '- Buy flour\n- Feed| starter\n',
        false,
      ),
      (
        'outdent on a list item is exactly the desktop source mode edit',
        '- Buy flour\n  - Feed| starter\n',
        true,
      ),
      (
        'indent on a numbered item is exactly the desktop source mode edit',
        '1. Buy flour\n2. Feed| starter\n',
        false,
      ),
      (
        'indent on a task item is exactly the desktop source mode edit',
        '- [ ] Buy flour\n- [ ] Feed| starter\n',
        false,
      ),
    ]) {
      test(name, () {
        final (text, selection) = _parse(marked);
        final expected = indentListItems(
          text,
          selection,
          outdent: outdent,
          source: true,
        );
        expect(expected, isNotNull, reason: 'the desktop moves it');
        expect(indentLines(text, selection, outdent: outdent), expected);
      });
    }

    test('indent over a selection reaching into the next item moves both by the source mode rule', () {
      // The extent sits inside the third line marker: Source mode touches
      // that whole line, live preview only its text.
      const text = '- Buy flour\n- Feed starter\n- Order bulbs\n';
      final selection = SegmentSelection(
        baseOffset: text.indexOf('Feed'),
        extentOffset: text.indexOf('- Order') + 1,
      );
      final source = indentListItems(text, selection, source: true);
      final live = indentListItems(text, selection);
      expect(source, isNotNull);
      expect(source, isNot(live), reason: 'the case tells the rules apart');
      expect(
        source!.apply(text),
        '- Buy flour\n  - Feed starter\n  - Order bulbs\n',
      );

      expect(indentLines(text, selection), source);
    });

    test('outdent over a selection of two items moves both', () {
      const text = '- Buy flour\n  - Feed starter\n  - Order bulbs\n';
      final selection = SegmentSelection(
        baseOffset: text.indexOf('Feed'),
        extentOffset: text.indexOf('bulbs'),
      );
      final expected = indentListItems(
        text,
        selection,
        outdent: true,
        source: true,
      );
      expect(expected, isNotNull);
      expect(
        expected!.apply(text),
        '- Buy flour\n- Feed starter\n- Order bulbs\n',
      );
      expect(indentLines(text, selection, outdent: true), expected);
    });

    test(
      'indent and outdent move a list item but change nothing on a prose line',
      () {
        const text = 'Feed the starter\n- Buy flour\n- Order bulbs\n';
        final item = SegmentSelection.collapsed(text.indexOf('bulbs'));
        expect(
          indentLines(text, item),
          indentListItems(text, item, source: true),
        );
        expect(indentLines(text, item), isNotNull, reason: 'the item moves');

        final prose = SegmentSelection.collapsed(text.indexOf('starter'));
        expect(indentLines(text, prose), isNull);
        expect(indentLines(text, prose, outdent: true), isNull);
      },
    );
  });

  group('AC8 AC9 marker rules a marked line is toggled by', () {
    for (final (name, before, after) in [
      ('checklist replaces a star bullet', '* Buy| flour', '- [ ] Buy| flour'),
      ('checklist replaces a plus bullet', '+ Buy| flour', '- [ ] Buy| flour'),
      (
        'checklist replaces a parenthesis numbered marker',
        '3) Buy| flour',
        '- [ ] Buy| flour',
      ),
      (
        'checklist replaces a two digit numbered marker',
        '12. Buy| flour',
        '- [ ] Buy| flour',
      ),
      (
        'checklist removes an upper case checked task marker',
        '- [X] Buy| flour',
        'Buy| flour',
      ),
      (
        'checklist removes a star task marker',
        '* [ ] Buy| flour',
        'Buy| flour',
      ),
      (
        'checklist inserts after a tab indentation',
        '\tBuy| flour',
        '\t- [ ] Buy| flour',
      ),
      (
        'checklist removes a task marker keeping the indentation',
        '  - [x] Buy| flour',
        '  Buy| flour',
      ),
      ('bullet removes a star bullet', '* Buy| flour', 'Buy| flour'),
      ('bullet removes a plus bullet', '+ Buy| flour', 'Buy| flour'),
      (
        'bullet replaces a checked task marker',
        '- [x] Buy| flour',
        '- Buy| flour',
      ),
      (
        'bullet replaces a parenthesis numbered marker',
        '3) Buy| flour',
        '- Buy| flour',
      ),
      (
        'bullet removes a bullet marker keeping the indentation',
        '    - Buy| flour',
        '    Buy| flour',
      ),
      (
        'bullet on a line holding a dash in its text adds a marker',
        'Buy-| flour',
        '- Buy-| flour',
      ),
    ]) {
      test(name, () {
        final edit = name.startsWith('checklist')
            ? toggleChecklist
            : toggleBullet;
        expect(_run(edit, before), after);
      });
    }
  });

  group('AC8 AC9 a task box ending its line is a task', () {
    for (final (name, before, after) in [
      ('checklist removes an unchecked box ending the line', '- [ ]|', '|'),
      ('checklist removes a checked box ending the line', '- [x]|', '|'),
      (
        'checklist removes a box ending the text after a line',
        'Buy flour\n- [ ]|',
        'Buy flour\n|',
      ),
      (
        'checklist removes a box ending a line between lines',
        'Buy flour\n- [x]|\nFeed starter',
        'Buy flour\n|\nFeed starter',
      ),
      (
        'checklist removes a box ending a line before a carriage return',
        '- [ ]|\r\nFeed starter',
        '|\r\nFeed starter',
      ),
      ('checklist removes an indented box ending the line', '  - [ ]|', '  |'),
      ('bullet replaces an unchecked box ending the line', '- [ ]|', '- |'),
      ('bullet replaces a checked box ending the line', '- [x]|', '- |'),
      (
        'bullet replaces a box ending a line between lines',
        'Buy flour\n- [ ]|\nFeed starter',
        'Buy flour\n- |\nFeed starter',
      ),
      (
        'checklist reads a box followed by text as a bullet',
        '- [ ]x|',
        '- [ ] [ ]x|',
      ),
      (
        'bullet removes a bullet before a box followed by text',
        '- [ ]x|',
        '[ ]x|',
      ),
    ]) {
      test(name, () {
        final edit = name.startsWith('checklist')
            ? toggleChecklist
            : toggleBullet;
        expect(_run(edit, before), after);
      });
    }

    test('checklist twice on an empty line removes its marker again', () {
      final (text, selection) = _parse('|');
      final first = toggleChecklist(text, selection)!;
      final added = first.apply(text);
      expect(added, '- [ ] ');
      // Backspace once, as a keyboard does, then checklist again.
      final trimmed = added.substring(0, added.length - 1);
      final second = toggleChecklist(
        trimmed,
        SegmentSelection.collapsed(trimmed.length),
      )!;
      expect(second.apply(trimmed), '');
    });
  });

  group('AC8 AC9 caret and range rules', () {
    for (final (name, edit, before, after) in <(String, _Edit, String, String)>[
      (
        'a caret inside a task marker lands after the new text when it is removed',
        toggleChecklist,
        '-| [ ] Buy flour',
        '|Buy flour',
      ),
      (
        'a caret before a marker lands after the replaced marker',
        toggleBullet,
        '|1. Buy flour',
        '- |Buy flour',
      ),
      (
        'a caret inside a numbered marker lands after the replaced marker',
        toggleChecklist,
        '1|. Buy flour',
        '- [ ] |Buy flour',
      ),
      (
        'a caret before the indentation stays before it',
        toggleBullet,
        '|  Buy flour',
        '|  - Buy flour',
      ),
      (
        'a caret at the end of the line keeps its place after the marker',
        toggleBullet,
        'Buy flour|',
        '- Buy flour|',
      ),
      (
        'a caret at the end of the text after a newline toggles the empty last line',
        toggleBullet,
        'Buy flour\n|',
        'Buy flour\n- |',
      ),
      (
        'a caret on the first line of several is moved by that line only',
        toggleChecklist,
        'Buy| flour\nFeed starter',
        '- [ ] Buy| flour\nFeed starter',
      ),
      (
        'a selection keeps both ends on their lines',
        toggleBullet,
        '«Buy flour\nFeed starter»',
        '- «Buy flour\n- Feed starter»',
      ),
      (
        'a range ending at the start of a line leaves that line alone',
        toggleBullet,
        '«Buy flour\nFeed starter\n»Order bulbs',
        '- «Buy flour\n- Feed starter\n»Order bulbs',
      ),
      (
        'a range inside one line changes only that line',
        toggleChecklist,
        'Feed\nBu«y flo»ur\nOrder',
        'Feed\n- [ ] Bu«y flo»ur\nOrder',
      ),
      (
        'a range starting at the end of a line touches that line',
        toggleBullet,
        'Feed«\nBuy» flour\nOrder',
        '- Feed«\n- Buy» flour\nOrder',
      ),
    ]) {
      test(name, () => expect(_run(edit, before), after));
    }

    test('a reversed selection changes the same lines as a forward one', () {
      const text = 'Feed\nBuy flour\nOrder bulbs';
      final from = text.indexOf('Buy');
      final to = text.indexOf('Order') + 2;
      final forward = toggleBullet(
        text,
        SegmentSelection(baseOffset: from, extentOffset: to),
      );
      final reversed = toggleBullet(
        text,
        SegmentSelection(baseOffset: to, extentOffset: from),
      );
      expect(forward, isNotNull);
      expect(reversed, isNotNull);
      expect(reversed!.apply(text), forward!.apply(text));
      expect(forward.apply(text), 'Feed\n- Buy flour\n- Order bulbs');
      expect(reversed.selection!.baseOffset, forward.selection!.extentOffset);
      expect(reversed.selection!.extentOffset, forward.selection!.baseOffset);
    });

    test(
      'a selection from the first character of the text touches line one',
      () {
        final (text, selection) = _parse('«Buy flour\nFeed» starter\nOrder');
        expect(
          toggleChecklist(text, selection)!.apply(text),
          '- [ ] Buy flour\n- [ ] Feed starter\nOrder',
        );
      },
    );
  });

  group('AC8 AC9 mixed lines', () {
    test(
      'bullet over a bulleted line and a plain line marks only the plain one',
      () {
        final (text, selection) = _parse('«- Buy flour\nFeed starter»');
        expect(
          toggleBullet(text, selection)!.apply(text),
          '- Buy flour\n- Feed starter',
        );
      },
    );

    test(
      'bullet over a plain line and a bulleted line marks only the plain one',
      () {
        final (text, selection) = _parse('«Buy flour\n- Feed starter»');
        expect(
          toggleBullet(text, selection)!.apply(text),
          '- Buy flour\n- Feed starter',
        );
      },
    );

    test(
      'checklist over a task line and a bullet line replaces only the bullet',
      () {
        final (text, selection) = _parse('«- [ ] Buy flour\n- Feed starter»');
        expect(
          toggleChecklist(text, selection)!.apply(text),
          '- [ ] Buy flour\n- [ ] Feed starter',
        );
      },
    );

    test(
      'checklist over a plain line and a task line marks only the plain one',
      () {
        final (text, selection) = _parse('«Buy flour\n- [x] Feed starter»');
        expect(
          toggleChecklist(text, selection)!.apply(text),
          '- [ ] Buy flour\n- [x] Feed starter',
        );
      },
    );

    test(
      'checklist over an unchecked and a checked line removes both markers',
      () {
        final (text, selection) = _parse(
          '«- [ ] Buy flour\n- [x] Feed starter»',
        );
        expect(
          toggleChecklist(text, selection)!.apply(text),
          'Buy flour\nFeed starter',
        );
      },
    );

    test(
      'bullet over two bulleted lines and a blank between marks the blank',
      () {
        final (text, selection) = _parse('«- Buy flour\n\n- Feed starter»');
        expect(
          toggleBullet(text, selection)!.apply(text),
          '- Buy flour\n- \n- Feed starter',
        );
      },
    );
  });
}
