// WI #328 (Spec #327 R1-R9, TD1, TD2; ruling D1): the pure-Dart table
// writer. Inserted shapes, header parsing and escaping, the cell an offset
// maps to, every table action with its disabled rules, normalization,
// terminators, the caret after each action, and insert placement.
//
// Texts carry the caret as a `‸` marker (one UTF-16 unit, never in a table
// here): `_m` strips it and gives its offset; `_mark` puts it back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/attachment_insert.dart';
import 'package:open_memex_app/src/editor/markdown_lines.dart';
import 'package:open_memex_app/src/editor/markdown_table.dart';
import 'package:open_memex_app/src/editor/segments.dart';
import 'package:open_memex_app/src/editor/table_edits.dart';

const _caret = '‸';

/// [marked] without its one `‸`, and the marker's offset.
({String text, int offset}) _m(String marked) {
  final i = marked.indexOf(_caret);
  expect(i, isNot(-1), reason: 'the text carries a caret marker');
  expect(marked.indexOf(_caret, i + 1), -1, reason: 'one marker only');
  return (text: marked.replaceFirst(_caret, ''), offset: i);
}

/// [text] with a `‸` at [offset].
String _mark(String text, int offset) =>
    text.replaceRange(offset, offset, _caret);

/// [lines] joined by `\n`.
String _lines(List<String> lines) => lines.join('\n');

/// [text] after [edit], with the edit's caret marked.
String _applied(String text, TableEdit edit) {
  expect(edit.start, inInclusiveRange(0, text.length), reason: 'start fits');
  expect(edit.end, inInclusiveRange(edit.start, text.length), reason: 'end');
  final out = text.replaceRange(edit.start, edit.end, edit.replacement);
  expect(edit.caret, inInclusiveRange(0, out.length), reason: 'caret fits');
  return _mark(out, edit.caret);
}

/// [action] at the marked offset of [marked] (target and caret), as the
/// marked result, or null for no edit.
String? _act(String marked, TableAction action) {
  final m = _m(marked);
  final edit = applyTableAction(m.text, target: m.offset, action: action);
  return edit == null ? null : _applied(m.text, edit);
}

/// [action] at [target] in [text] with the caret at [caret], as the marked
/// result, or null for no edit.
String? _actWithCaret(
  String text,
  TableAction action, {
  required int target,
  required int caret,
}) {
  final edit = applyTableAction(
    text,
    target: target,
    action: action,
    caret: caret,
  );
  return edit == null ? null : _applied(text, edit);
}

/// The table target at [offset] of [text], which must exist.
TableTarget _target(String text, int offset) {
  final target = tableTargetAt(text, offset);
  expect(target, isNotNull, reason: 'offset $offset is on a table line');
  return target!;
}

/// The edit [action] makes at [target], which must exist.
TableEdit _edit(
  String text, {
  required int target,
  required TableAction action,
  int? caret,
}) {
  final edit = applyTableAction(
    text,
    target: target,
    action: action,
    caret: caret,
  );
  expect(edit, isNotNull, reason: '$action at $target makes an edit');
  return edit!;
}

/// The cell the marked offset of [marked] maps to, or null.
TableCellRef? _cellAt(String marked) {
  final m = _m(marked);
  return tableTargetAt(m.text, m.offset)?.cell;
}

/// A normalized two-column table ending the text without a terminator.
const _tHeader = '| Name | Qty |';
const _tDelim = '| ---- | --- |';
const _tTea = '| tea  | 2   |';
const _tMilk = '| milk | 10  |';
const _t = '$_tHeader\n$_tDelim\n$_tTea\n$_tMilk';

/// [_t] between text above and below it.
String _inNote(String table) => 'Shopping\n\n$table\n\nDone';

void main() {
  group('inserted table shape (AC1, R1)', () {
    test('three columns by two rows with no headers writes blank header cells and plain delimiters', () {
      expect(
        buildTable(columns: 3, rows: 2),
        _lines([
          '|     |     |     |',
          '| --- | --- | --- |',
          '|     |     |     |',
          '|     |     |     |',
        ]),
      );
    });

    test('one column by one row is the smallest table', () {
      expect(
        buildTable(columns: 1, rows: 1),
        _lines(['|     |', '| --- |', '|     |']),
      );
    });

    test('every inserted size parses as a table with that many columns and body rows, all left aligned', () {
      for (final (columns, rows) in [(1, 1), (2, 5), (7, 3), (20, 100)]) {
        final table = buildTable(columns: columns, rows: rows);
        expect(table.endsWith('\n'), isFalse, reason: 'no last terminator');
        final parsed = parseTable(table);
        expect(parsed, isNotNull, reason: '$columns x $rows parses');
        expect(parsed!.columnCount, columns);
        expect(parsed.body.length, rows);
        expect(parsed.alignments, everyElement(TableAlign.left));
        expect(normalizeTable(table), table, reason: 'already normalized');
      }
    });
  });

  group('header names (AC2, R2)', () {
    test('header items are split on commas and trimmed of spaces and tabs', () {
      expect(parseTableHeaders('Name, Date, Notes'), ['Name', 'Date', 'Notes']);
      expect(parseTableHeaders(' \tName\t ,  Due date '), ['Name', 'Due date']);
      expect(parseTableHeaders('Solo'), ['Solo']);
    });

    test('blank items make blank header cells', () {
      expect(parseTableHeaders('a, , c'), ['a', '', 'c']);
      expect(parseTableHeaders('a, b,'), ['a', 'b', '']);
      expect(parseTableHeaders(','), ['', '']);
    });

    test('empty or whitespace only headers count as no names', () {
      expect(parseTableHeaders(' \tx '), ['x'], reason: 'one visible char');
      expect(parseTableHeaders(''), isNull);
      expect(parseTableHeaders('   '), isNull);
      expect(parseTableHeaders(' \t '), isNull);
    });

    test('header names fill the header row padded to their widths', () {
      expect(
        buildTable(columns: 3, rows: 1, headers: ['Name', '', 'Notes']),
        _lines([
          '| Name |     | Notes |',
          '| ---- | --- | ----- |',
          '|      |     |       |',
        ]),
      );
    });

    test('a lone comma inserts two blank columns', () {
      final headers = parseTableHeaders(',');
      expect(
        buildTable(columns: 2, rows: 1, headers: headers),
        _lines(['|     |     |', '| --- | --- |', '|     |     |']),
      );
    });
  });

  group('header escaping (AC3, R2)', () {
    test('an unescaped pipe in a header name is written escaped', () {
      expect(
        buildTable(columns: 2, rows: 1, headers: ['a|b', 'c']),
        _lines([r'| a\|b | c   |', '| ---- | --- |', '|      |     |']),
      );
    });

    test('escaped pipes and wikilink pipes stay and every header line splits into C cells', () {
      final cases = <(String, String)>[
        ('a|b', r'a\|b'),
        (r'x\|y', r'x\|y'),
        (r'x\\|y', r'x\\\|y'),
        ('[[Plan|alias]]', '[[Plan|alias]]'),
        ('see [[Plan|alias]] or a|b', r'see [[Plan|alias]] or a\|b'),
        ('|', r'\|'),
        ('a||b', r'a\|\|b'),
      ];
      for (final (name, written) in cases) {
        final table = buildTable(columns: 3, rows: 1, headers: [name, 'x', '']);
        final header = table.split('\n').first;
        final line = splitTableLine(header);
        expect(line.cells.length, 3, reason: 'header of $name splits in 3');
        expect(line.cells.first.text(header), written, reason: name);
        expect(parseTable(table)?.columnCount, 3, reason: '$name parses');
      }
    });
  });

  group('header names that join into a wikilink (AC3, R2)', () {
    test('header names that would form a wikilink across a cell pipe still give a table', () {
      final cases = <(List<String>, String)>[
        (['[[a', 'b]]'], r'| [\[a | b]] |'),
        (
          ['[[Note|Alias', 'with comma]]'],
          r'| [\[Note\|Alias | with comma]] |',
        ),
      ];
      for (final (names, written) in cases) {
        final table = buildTable(columns: 2, rows: 1, headers: names);
        final header = table.split('\n').first;
        expect(header, written, reason: '$names');
        expect(splitTableLine(header).cells.length, 2, reason: '$names');
        expect(parseTable(table)?.columnCount, 2, reason: '$names parses');
        final kinds = classifyLines(
          table,
          atSegmentStart: true,
        ).map((line) => line.kind).toList();
        expect(kinds, [
          MdLineKind.tableHeader,
          MdLineKind.tableDelimiter,
          MdLineKind.tableBody,
        ], reason: '$names classifies as a table');
        expect(
          tableTargetAt(table, 0),
          isNotNull,
          reason: '$names has actions',
        );
      }
    });

    test('a complete wikilink inside one header name is left as it is', () {
      final table = buildTable(
        columns: 2,
        rows: 1,
        headers: ['[[Note|Alias]]', 'b'],
      );
      expect(table.split('\n').first, '| [[Note|Alias]] | b   |');
    });
  });

  group('cell mapping (AC7, R4)', () {
    const base = [
      'Intro',
      '| Name | Status |',
      '| ---- | :----: |',
      '| tea  | done   |',
      '| x |',
      '| a | b | extra |',
      r'| a \| b | [[Plan|alias]] |',
      '|      |        |',
      'Outro',
    ];

    /// [base] with line [line] replaced by [marked] (the same line with a
    /// caret marker).
    String at(int line, String marked) {
      expect(marked.replaceFirst(_caret, ''), base[line], reason: 'same line');
      final lines = [...base];
      lines[line] = marked;
      return _lines(lines);
    }

    test('header line offsets map to row 0 by the last cell starting at or before them', () {
      expect(_cellAt(at(1, '| Na‸me | Status |')), const TableCellRef(0, 0));
      expect(_cellAt(at(1, '| Name | ‸Status |')), const TableCellRef(0, 1));
      expect(_cellAt(at(1, '| Name | Stat‸us |')), const TableCellRef(0, 1));
      expect(_cellAt(at(1, '| Name ‸| Status |')), const TableCellRef(0, 0));
      expect(_cellAt(at(1, '| Name | Status |‸')), const TableCellRef(0, 1));
    });

    test('an offset before the first cell maps to column 0', () {
      expect(_cellAt(at(1, '‸| Name | Status |')), const TableCellRef(0, 0));
      expect(_cellAt(at(3, '‸| tea  | done   |')), const TableCellRef(1, 0));
    });

    test(
      'delimiter line offsets map to row 0 at the column of the same rule',
      () {
        expect(_cellAt(at(2, '| -‸--- | :----: |')), const TableCellRef(0, 0));
        expect(_cellAt(at(2, '| ---- | :-‸---: |')), const TableCellRef(0, 1));
        expect(_cellAt(at(2, '| ---- | ‸:----: |')), const TableCellRef(0, 1));
        expect(_cellAt(at(2, '‸| ---- | :----: |')), const TableCellRef(0, 0));
      },
    );

    test('body line offsets map to their row and cell', () {
      expect(_cellAt(at(3, '| te‸a  | done   |')), const TableCellRef(1, 0));
      expect(_cellAt(at(3, '| tea  | do‸ne   |')), const TableCellRef(1, 1));
      expect(_cellAt(at(3, '| tea  | done   |‸')), const TableCellRef(1, 1));
    });

    test('a short row maps by its own cells', () {
      expect(_cellAt(at(4, '| ‸x |')), const TableCellRef(2, 0));
      expect(_cellAt(at(4, '| x |‸')), const TableCellRef(2, 0));
    });

    test('a cell beyond the header count maps to the last column', () {
      expect(_cellAt(at(5, '| a | b | ex‸tra |')), const TableCellRef(3, 1));
      expect(_cellAt(at(5, '| a | b ‸| extra |')), const TableCellRef(3, 1));
    });

    test('escaped pipes and wikilink pipes never split a cell', () {
      expect(
        _cellAt(at(6, r'| a \| ‸b | [[Plan|alias]] |')),
        const TableCellRef(4, 0),
      );
      expect(
        _cellAt(at(6, r'| a \|‸ b | [[Plan|alias]] |')),
        const TableCellRef(4, 0),
      );
      expect(
        _cellAt(at(6, r'| a \| b | [[Plan|al‸ias]] |')),
        const TableCellRef(4, 1),
      );
    });

    test('an offset just after the opening pipe and space of an empty cell maps to that cell', () {
      expect(_cellAt(at(7, '| ‸     |        |')), const TableCellRef(5, 0));
      expect(_cellAt(at(7, '|      | ‸       |')), const TableCellRef(5, 1));
    });

    test('offsets off the table lines map to no table', () {
      // Control: the next line start is on the table.
      expect(_cellAt(at(1, '‸| Name | Status |')), isNotNull);
      expect(_cellAt(at(0, 'Intro‸')), isNull);
      expect(_cellAt(at(0, 'In‸tro')), isNull);
      expect(_cellAt(at(0, '‸Intro')), isNull);
      expect(_cellAt(at(8, 'Out‸ro')), isNull);
      expect(_cellAt(at(8, '‸Outro')), isNull);
      expect(tableTargetAt('no table here', 3), isNull);
      expect(tableTargetAt('', 0), isNull);
    });

    test(
      'the target reports the table range, its column and body row counts',
      () {
        final text = _lines(base);
        final target = tableTargetAt(text, text.indexOf('done'));
        expect(target, isNotNull);
        expect(target!.start, 'Intro\n'.length);
        expect(target.end, text.indexOf('\nOutro'));
        expect(target.columnCount, 2);
        expect(target.bodyRowCount, 5);
        expect(target.cell, const TableCellRef(1, 1));
      },
    );

    test('the target reports its column alignment and a plain delimiter counts as left', () {
      const table =
          '| a   | b    | c     | d    |\n'
          '| --- | :--- | :---: | ---: |\n'
          '| 1   | 2    | 3     | 4    |';
      final expected = [
        TableAlign.left,
        TableAlign.left,
        TableAlign.center,
        TableAlign.right,
      ];
      for (var c = 0; c < 4; c++) {
        final offset = table.indexOf('${c + 1}');
        final target = _target(table, offset);
        expect(target.cell, TableCellRef(1, c));
        expect(target.alignment, expected[c], reason: 'column $c');
      }
    });

    test('a header only table maps its header and delimiter lines', () {
      const table = '| a   | b   |\n| --- | --- |';
      final target = _target(table, table.indexOf('b'));
      expect(target.cell, const TableCellRef(0, 1));
      expect(target.bodyRowCount, 0);
      expect(target.end, table.length);
    });
  });

  group('cell refs', () {
    test('cell refs built at run time compare by row and column', () {
      final rows = [for (var i = 0; i < 3; i++) i];
      final a = TableCellRef(rows[1], rows[2]);
      final b = TableCellRef(rows[1], rows[2]);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(TableCellRef(rows[2], rows[1])));
      expect(a, isNot(TableCellRef(rows[1], rows[1])));
      expect(a.row, 1);
      expect(a.column, 2);
    });
  });

  group('disabled actions (AC8, AC10, R5)', () {
    test('on the header row Add Row Above and Delete Row are disabled and the rest enabled', () {
      for (final offset in [_t.indexOf('Qty'), _t.indexOf('---- |') + 1]) {
        final target = _target(_t, offset);
        expect(target.cell.row, 0);
        expect(target.isEnabled(TableAction.addRowAbove), isFalse);
        expect(target.isEnabled(TableAction.deleteRow), isFalse);
        for (final action in [
          TableAction.addRowBelow,
          TableAction.addColumnLeft,
          TableAction.addColumnRight,
          TableAction.deleteColumn,
          TableAction.alignLeft,
          TableAction.alignCenter,
          TableAction.alignRight,
        ]) {
          expect(target.isEnabled(action), isTrue, reason: '$action');
        }
      }
    });

    test('on a body row every action is enabled', () {
      final target = _target(_t, _t.indexOf('milk'));
      expect(target.cell, const TableCellRef(2, 0));
      for (final action in TableAction.values) {
        expect(target.isEnabled(action), isTrue, reason: '$action');
      }
    });

    test('Delete Column is disabled on a one column table', () {
      const table = '| a   |\n| --- |\n| x   |';
      final body = _target(table, table.indexOf('x'));
      expect(body.isEnabled(TableAction.deleteColumn), isFalse);
      expect(body.isEnabled(TableAction.deleteRow), isTrue);
      expect(body.isEnabled(TableAction.addColumnRight), isTrue);
      final header = _target(table, table.indexOf('a'));
      expect(header.isEnabled(TableAction.deleteColumn), isFalse);
    });

    test('disabled actions make no edit', () {
      // Control: an enabled action on the same header cell edits.
      expect(
        _act(
          _lines(['| Na‸me | Qty |', _tDelim, _tTea, _tMilk]),
          TableAction.addRowBelow,
        ),
        isNotNull,
      );
      expect(
        _act(
          _lines(['| Na‸me | Qty |', _tDelim, _tTea, _tMilk]),
          TableAction.addRowAbove,
        ),
        isNull,
      );
      expect(
        _act(
          _lines(['| Na‸me | Qty |', _tDelim, _tTea, _tMilk]),
          TableAction.deleteRow,
        ),
        isNull,
      );
      expect(
        _act(
          _lines([_tHeader, '| -‸--- | --- |', _tTea, _tMilk]),
          TableAction.addRowAbove,
        ),
        isNull,
      );
      expect(
        _act(
          _lines([_tHeader, '| ---- | -‸-- |', _tTea, _tMilk]),
          TableAction.deleteRow,
        ),
        isNull,
      );
      expect(
        _act('| a   |\n| --- |\n| ‸x   |', TableAction.deleteColumn),
        isNull,
      );
    });

    test('an offset off any table makes no edit', () {
      // Control: the same action on a table cell of the same text edits.
      expect(
        _act(
          _mark(_inNote(_t), _inNote(_t).indexOf('tea')),
          TableAction.addRowBelow,
        ),
        isNotNull,
      );
      for (final action in TableAction.values) {
        expect(_act(_mark(_inNote(_t), 3), action), isNull, reason: '$action');
      }
    });
  });

  group('add row (AC8, R5)', () {
    test('Add Row Above puts a blank body row above the target row', () {
      expect(
        _act(
          _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk])),
          TableAction.addRowAbove,
        ),
        _inNote(_lines([_tHeader, _tDelim, '|      | ‸    |', _tTea, _tMilk])),
      );
      expect(
        _act(
          _lines([_tHeader, _tDelim, '| t‸ea  | 2   |', _tMilk]),
          TableAction.addRowAbove,
        ),
        _lines([_tHeader, _tDelim, '| ‸     |     |', _tTea, _tMilk]),
      );
    });

    test('Add Row Below puts a blank body row below the target row', () {
      expect(
        _act(
          _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk])),
          TableAction.addRowBelow,
        ),
        _inNote(_lines([_tHeader, _tDelim, _tTea, '|      | ‸    |', _tMilk])),
      );
    });

    test('Add Row Below on the header row makes the first body row', () {
      expect(
        _act(
          _lines(['| Name | Q‸ty |', _tDelim, _tTea, _tMilk]),
          TableAction.addRowBelow,
        ),
        _lines([_tHeader, _tDelim, '|      | ‸    |', _tTea, _tMilk]),
      );
      expect(
        _act(
          _lines([_tHeader, '| ---- | -‸-- |', _tTea, _tMilk]),
          TableAction.addRowBelow,
        ),
        _lines([_tHeader, _tDelim, '|      | ‸    |', _tTea, _tMilk]),
      );
    });

    test('Add Row Below on a header only table makes its first body row', () {
      expect(
        _act('| Name | ‸Qty |\n$_tDelim', TableAction.addRowBelow),
        _lines([_tHeader, _tDelim, '|      | ‸    |']),
      );
    });

    test('Add Row Below on the last row of the text appends a row with no terminator after it', () {
      expect(
        _act(
          _lines([_tHeader, _tDelim, _tTea, '| milk | ‸10  |']),
          TableAction.addRowBelow,
        ),
        _lines([_tHeader, _tDelim, _tTea, _tMilk, '|      | ‸    |']),
      );
    });

    test('a new row re-pads the whole table', () {
      expect(
        _act('|Name|Qty|\n|-|-|\n|‸tea|2|', TableAction.addRowBelow),
        _lines([_tHeader, _tDelim, _tTea, '| ‸     |     |']),
      );
    });
  });

  group('add column (AC9, R5)', () {
    test('Add Column Left puts a blank column left of the target column', () {
      expect(
        _act(
          _lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk]),
          TableAction.addColumnLeft,
        ),
        _lines([
          '| Name | ‸    | Qty |',
          '| ---- | --- | --- |',
          '| tea  |     | 2   |',
          '| milk |     | 10  |',
        ]),
      );
    });

    test('Add Column Right puts a blank column right of the target column', () {
      expect(
        _act(
          _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk])),
          TableAction.addColumnRight,
        ),
        _inNote(
          _lines([
            '| Name | Qty | ‸    |',
            '| ---- | --- | --- |',
            '| tea  | 2   |     |',
            '| milk | 10  |     |',
          ]),
        ),
      );
    });

    test('Add Column Left on the first column makes a new first column', () {
      expect(
        _act(
          _lines(['| Na‸me | Qty |', _tDelim, _tTea, _tMilk]),
          TableAction.addColumnLeft,
        ),
        _lines([
          '| ‸    | Name | Qty |',
          '| --- | ---- | --- |',
          '|     | tea  | 2   |',
          '|     | milk | 10  |',
        ]),
      );
    });

    test('a new column starts unaligned and the other columns keep their alignment', () {
      expect(
        _act(
          _lines(['| Name | Qty  |', '| ---- | ---: |', '| tea  | ‸2    |']),
          TableAction.addColumnLeft,
        ),
        _lines([
          '| Name | ‸    | Qty  |',
          '| ---- | --- | ---: |',
          '| tea  |     | 2    |',
        ]),
      );
    });

    test('a new column fills short rows and keeps excess cells after it', () {
      expect(
        _act(
          _lines([
            '| a   | b   |',
            '| --- | --- |',
            '| x   |',
            '| 1   | 2   | extra |',
            '| ‸y   | z   |',
          ]),
          TableAction.addColumnRight,
        ),
        _lines([
          '| a   | ‸    | b   |',
          '| --- | --- | --- |',
          '| x   |     |     |',
          '| 1   |     | 2   | extra |',
          '| y   |     | z   |',
        ]),
      );
    });
  });

  group('delete row and column (AC10, R5)', () {
    test('Delete Row removes the target body row', () {
      expect(
        _act(
          _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk])),
          TableAction.deleteRow,
        ),
        _inNote(_lines([_tHeader, _tDelim, '| milk | ‸10  |'])),
      );
    });

    test('deleting the last body row leaves a header only table', () {
      expect(
        _act(
          _lines([_tHeader, _tDelim, '| tea  | ‸2   |']),
          TableAction.deleteRow,
        ),
        _lines(['| Name | ‸Qty |', _tDelim]),
      );
      expect(
        _act(
          _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |'])),
          TableAction.deleteRow,
        ),
        _inNote(_lines(['| Name | ‸Qty |', _tDelim])),
      );
    });

    test('Delete Column removes the target column from every line', () {
      expect(
        _act(
          _lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk]),
          TableAction.deleteColumn,
        ),
        _lines(['| Name |', '| ---- |', '| ‸tea  |', '| milk |']),
      );
      expect(
        _act(
          _lines([
            '| A   | B     | C    |',
            '| --- | :---: | ---: |',
            '| 1   | ‸2     | 3    |',
          ]),
          TableAction.deleteColumn,
        ),
        _lines(['| A   | C    |', '| --- | ---: |', '| ‸1   | 3    |']),
      );
    });

    test('Delete Column re-pads the columns left behind', () {
      expect(
        _act(
          _lines([
            '| A   | Long header |',
            '| --- | ----------- |',
            '| ‸xx  | y           |',
          ]),
          TableAction.deleteColumn,
        ),
        _lines(['| Long header |', '| ----------- |', '| ‸y           |']),
      );
    });

    test('Delete Column on a short row keeps the row and its excess cells stay after the last padded cell', () {
      expect(
        _act(
          _lines([
            '| a   | ‸b   |',
            '| --- | --- |',
            '| x   |',
            '| 1   | 2   | extra |',
          ]),
          TableAction.deleteColumn,
        ),
        _lines(['| ‸a   |', '| --- |', '| x   |', '| 1   | extra |']),
      );
    });
  });

  group('align column (AC11, R5)', () {
    test(
      'Align Right writes a right delimiter stretched to the column width',
      () {
        expect(
          _act(
            _lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk]),
            TableAction.alignRight,
          ),
          _lines([
            '| Name | Qty  |',
            '| ---- | ---: |',
            '| tea  | ‸2    |',
            '| milk | 10   |',
          ]),
        );
      },
    );

    test('Align Center writes a centered delimiter and keeps the text left justified', () {
      expect(
        _act(
          _lines([_tHeader, _tDelim, '| t‸ea  | 2   |', _tMilk]),
          TableAction.alignCenter,
        ),
        _lines([
          '| Name  | Qty |',
          '| :---: | --- |',
          '| t‸ea   | 2   |',
          '| milk  | 10  |',
        ]),
      );
    });

    test('a plain delimiter column reports Left and Align Left on it writes a colon delimiter', () {
      final m = _m(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk]));
      expect(_target(m.text, m.offset).alignment, TableAlign.left);
      expect(
        _act(_mark(m.text, m.offset), TableAction.alignLeft),
        _lines([
          '| Name | Qty  |',
          '| ---- | :--- |',
          '| tea  | ‸2    |',
          '| milk | 10   |',
        ]),
      );
    });

    test('alignment delimiters stretch with dashes to a wide column', () {
      const wide =
          '| Description | Qty |\n| ----------- | --- |\n| x           | ‸1   |';
      final target = wide.indexOf('Description') + 2;
      String aligned(TableAction action) {
        final text = _m(wide).text;
        final edit = _edit(text, target: target, action: action);
        return text
            .replaceRange(edit.start, edit.end, edit.replacement)
            .split('\n')[1];
      }

      expect(aligned(TableAction.alignCenter), '| :---------: | --- |');
      expect(aligned(TableAction.alignRight), '| ----------: | --- |');
      expect(aligned(TableAction.alignLeft), '| :---------- | --- |');
    });

    test('an alignment the normalized column already has makes no edit', () {
      final left = _lines([
        '| Name | Qty  |',
        '| ---- | :--- |',
        '| tea  | ‸2    |',
      ]);
      // Control: another alignment on the same column edits.
      expect(_act(left, TableAction.alignRight), isNotNull);
      expect(_act(left, TableAction.alignLeft), isNull);
      final right = _lines([
        '| Name | Qty  |',
        '| ---- | ---: |',
        '| tea  | ‸2    |',
      ]);
      expect(_act(right, TableAction.alignRight), isNull);
      final center = _lines([
        '| Name  | Qty |',
        '| :---: | --- |',
        '| t‸ea   | 2   |',
      ]);
      expect(_act(center, TableAction.alignCenter), isNull);
    });

    test('the same alignment on a table that is not normalized still normalizes it', () {
      expect(
        _act(
          '| Name | Qty |\n| :- | --- |\n| t‸ea | 2 |',
          TableAction.alignLeft,
        ),
        _lines(['| Name | Qty |', '| :--- | --- |', '| t‸ea  | 2   |']),
      );
    });
  });

  group('normalization (AC12, R6)', () {
    test(
      'missing outer pipes are added with one space each side of every cell',
      () {
        expect(
          normalizeTable('Name|Qty\n-|-:\ntea|2'),
          _lines(['| Name | Qty  |', '| ---- | ---: |', '| tea  | 2    |']),
        );
      },
    );

    test('columns are padded to the widest cell with a minimum width of 3', () {
      expect(
        normalizeTable('|  a   |bb|\n|---|---|\n| longer text |  c |'),
        _lines([
          '| a           | bb  |',
          '| ----------- | --- |',
          '| longer text | c   |',
        ]),
      );
    });

    test('cell text stays left justified whatever the alignment', () {
      expect(
        normalizeTable('| a | b |\n|:-:|--:|\n| x | y |'),
        _lines(['| a     | b    |', '| :---: | ---: |', '| x     | y    |']),
      );
    });

    test(
      'cell text is kept byte for byte with escapes, wikilinks, code and tags',
      () {
        expect(
          normalizeTable(
            '|\ta \\| b\t| [[Plan|alias]] |\n|---|---|\n| `x  y` | #tag/sub |',
          ),
          _lines([
            r'| a \| b | [[Plan|alias]] |',
            '| ------ | -------------- |',
            '| `x  y` | #tag/sub       |',
          ]),
        );
      },
    );

    test('the header indentation is applied to every line', () {
      expect(
        normalizeTable('  | a | b |\n| --- | --- |\n   | c | d |'),
        _lines(['  | a   | b   |', '  | --- | --- |', '  | c   | d   |']),
      );
      expect(
        normalizeTable('| a | b |\n  |---|---|\n   | c | d |'),
        _lines(['| a   | b   |', '| --- | --- |', '| c   | d   |']),
      );
    });

    test('short rows get blank cells and excess cells stay unpadded after the last padded cell', () {
      expect(
        normalizeTable(
          '| a | b | c |\n|---|---|---|\n| x |\n| 1 | 2 | 3 | a much wider extra |  more |',
        ),
        _lines([
          '| a   | b   | c   |',
          '| --- | --- | --- |',
          '| x   |     |     |',
          '| 1   | 2   | 3   | a much wider extra | more |',
        ]),
      );
    });

    test('no trailing whitespace follows the last pipe', () {
      expect(
        normalizeTable('| a | b |   \n|---|---|\t\n| c | d |  '),
        _lines(['| a   | b   |', '| --- | --- |', '| c   | d   |']),
      );
    });

    test('normalizing a normalized table changes nothing', () {
      for (final table in [
        _t,
        _lines([
          '  | a   | b     |',
          '  | --- | :---: |',
          '  | x   |       | extra |',
        ]),
        buildTable(columns: 4, rows: 3),
      ]) {
        expect(normalizeTable(table), table);
      }
    });
  });

  group('terminators (AC13, R6)', () {
    test('normalization keeps each line terminator', () {
      expect(
        normalizeTable('a|b\r\n-|-\nc|d\r\n'),
        '| a   | b   |\r\n| --- | --- |\n| c   | d   |\r\n',
      );
      expect(
        normalizeTable('a|b\r\n-|-\r\nc|d'),
        '| a   | b   |\r\n| --- | --- |\r\n| c   | d   |',
      );
    });

    test('a new row uses the first terminator of the table', () {
      const before =
          '| a   | b   |\n| --- | --- |\r\n| ‸c   | d   |\r\n| e   | f   |';
      expect(
        _act(before, TableAction.addRowBelow),
        '| a   | b   |\n| --- | --- |\r\n| c   | d   |\r\n| ‸    |     |\n| e   | f   |',
      );
      expect(
        _act(before, TableAction.addRowAbove),
        '| a   | b   |\n| --- | --- |\r\n| ‸    |     |\n| c   | d   |\r\n| e   | f   |',
      );
    });

    test('a CRLF table ending the text without a terminator still has none after a new last row', () {
      expect(
        _act(
          '| a   | b   |\r\n| --- | --- |\r\n| ‸c   | d   |',
          TableAction.addRowBelow,
        ),
        '| a   | b   |\r\n| --- | --- |\r\n| c   | d   |\r\n| ‸    |     |',
      );
    });

    test('deleting the last row of a table ending the text leaves no terminator at the end', () {
      expect(
        _act(
          '| a   | b   |\r\n| --- | --- |\r\n| c   | d   |\r\n| ‸e   | f   |',
          TableAction.deleteRow,
        ),
        '| a   | b   |\r\n| --- | --- |\r\n| ‸c   | d   |',
      );
    });

    test('CRLF terminators around a table in a note are kept', () {
      expect(
        _act(
          'Intro\r\n| a | b |\r\n|---|---|\r\n| c | ‸d |\r\nOutro',
          TableAction.alignRight,
        ),
        'Intro\r\n| a   | b    |\r\n| --- | ---: |\r\n| c   | ‸d    |\r\nOutro',
      );
    });
  });

  group('caret after actions (AC14, R9)', () {
    test('Add Row and Add Column report the new cell as the caret cell', () {
      final m = _m(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk]));
      final expected = {
        TableAction.addRowAbove: const TableCellRef(1, 1),
        TableAction.addRowBelow: const TableCellRef(2, 1),
        TableAction.addColumnLeft: const TableCellRef(0, 1),
        TableAction.addColumnRight: const TableCellRef(0, 2),
      };
      for (final MapEntry(key: action, value: cell) in expected.entries) {
        final edit = applyTableAction(m.text, target: m.offset, action: action);
        expect(edit, isNotNull, reason: '$action');
        expect(edit!.caretCell, cell, reason: '$action');
        final out = m.text.replaceRange(edit.start, edit.end, edit.replacement);
        expect(
          tableTargetAt(out, edit.caret)?.cell,
          cell,
          reason: '$action maps back',
        );
      }
    });

    test('Delete Row keeps a caret in a surviving cell at the same offset in its text', () {
      final text = _m(
        _inNote(_lines([_tHeader, _tDelim, '| tea  | ‸2   |', _tMilk])),
      ).text;
      final edit = _edit(
        text,
        target: text.indexOf('2   |'),
        action: TableAction.deleteRow,
        caret: text.indexOf('milk') + 2,
      );
      expect(
        _applied(text, edit),
        _inNote(_lines([_tHeader, _tDelim, '| mi‸lk | 10  |'])),
      );
      expect(edit.caretCell, const TableCellRef(1, 0));
    });

    test('Align keeps the caret at the same offset in its cell text when cells move', () {
      final text = _m('|Name|Qty|\n|---|---|\n|tea|‸2|').text;
      expect(
        _actWithCaret(
          text,
          TableAction.alignRight,
          target: text.indexOf('2|'),
          caret: text.indexOf('tea') + 2,
        ),
        _lines(['| Name | Qty  |', '| ---- | ---: |', '| te‸a  | 2    |']),
      );
    });

    test(
      'Delete Column keeps a caret in another column at the same offset',
      () {
        final text = _t;
        final edit = _edit(
          text,
          target: text.indexOf('10'),
          action: TableAction.deleteColumn,
          caret: text.indexOf('Name') + 2,
        );
        expect(
          _applied(text, edit),
          _lines(['| Na‸me |', '| ---- |', '| tea  |', '| milk |']),
        );
        expect(edit.caretCell, const TableCellRef(0, 0));
      },
    );

    test('a deleted row moves the caret to the row below, or above when it was last', () {
      final below = _edit(
        _t,
        target: _t.indexOf('2   |'),
        action: TableAction.deleteRow,
      );
      expect(below.caretCell, const TableCellRef(1, 1));
      final above = _edit(
        _t,
        target: _t.indexOf('10'),
        action: TableAction.deleteRow,
      );
      expect(
        _applied(_t, above),
        _lines([_tHeader, _tDelim, '| tea  | ‸2   |']),
      );
      expect(above.caretCell, const TableCellRef(1, 1));
    });

    test('a deleted column moves the caret to the column left, or right when it was first', () {
      final left = _edit(
        _t,
        target: _t.indexOf('10'),
        action: TableAction.deleteColumn,
      );
      expect(left.caretCell, const TableCellRef(2, 0));
      final right = _edit(
        _t,
        target: _t.indexOf('milk'),
        action: TableAction.deleteColumn,
      );
      expect(
        _applied(_t, right),
        _lines(['| Qty |', '| --- |', '| 2   |', '| ‸10  |']),
      );
      expect(right.caretCell, const TableCellRef(2, 0));
    });

    test('a caret in a column right of a deleted column shifts one column left and keeps its offset', () {
      final edit = _edit(
        _t,
        target: _t.indexOf('Name'),
        action: TableAction.deleteColumn,
        caret: _t.indexOf('10') + 1,
      );
      expect(
        _applied(_t, edit),
        _lines(['| Qty |', '| --- |', '| 2   |', '| 1‸0  |']),
      );
      expect(edit.caretCell, const TableCellRef(2, 0));
    });

    test(
      'a caret before the table stays where it was after Delete and Align',
      () {
        final text = _inNote(_t);
        for (final action in [
          TableAction.deleteRow,
          TableAction.deleteColumn,
          TableAction.alignCenter,
        ]) {
          final edit = _edit(
            text,
            target: text.indexOf('tea'),
            action: action,
            caret: 4,
          );
          expect(edit.caret, 4, reason: '$action');
          expect(edit.caretCell, isNull, reason: '$action');
        }
      },
    );

    test('a caret after the table maps through the edit', () {
      final text = _inNote('|Name|Qty|\n|---|---|\n|tea|2|');
      final caret = text.indexOf('Done') + 2;
      for (final action in [
        TableAction.deleteRow,
        TableAction.deleteColumn,
        TableAction.alignRight,
      ]) {
        final edit = _edit(
          text,
          target: text.indexOf('tea'),
          action: action,
          caret: caret,
        );
        final marked = _applied(text, edit);
        expect(marked, endsWith('\n\nDo‸ne'), reason: '$action');
        expect(edit.caretCell, isNull, reason: '$action');
      }
    });

    test('a caret on the delimiter line lands at the header text start never inside an emoji', () {
      const emoji = '\u{1F600}\u{1F600}';
      for (final action in [TableAction.alignRight, TableAction.alignCenter]) {
        final result = _act(
          _lines(['| $emoji | b |', '| -‸-- | --- |', '| 1 | 2 |']),
          action,
        );
        expect(result, isNotNull, reason: '$action');
        final caret = result!.indexOf(_caret);
        expect(result.substring(caret + 1, caret + 1 + emoji.length), emoji);
        expect(result.substring(caret - 2, caret), '| ', reason: '$action');
      }
      final deleted = _act(
        _lines(['| $emoji | b |', '| --‸- | --- |', '| 1 | 2 |']),
        TableAction.deleteColumn,
      );
      expect(deleted, _lines(['| ‸b   |', '| --- |', '| 2   |']));
    });

    test('a caret on the delimiter line counts as its header cell', () {
      expect(
        _act(
          _lines([_tHeader, '| ---- | ‸--- |', _tTea, _tMilk]),
          TableAction.alignRight,
        ),
        _lines([
          '| Name | ‸Qty  |',
          '| ---- | ---: |',
          '| tea  | 2    |',
          '| milk | 10   |',
        ]),
      );
      final edit = _edit(
        _t,
        target: _t.indexOf('10'),
        action: TableAction.deleteRow,
        caret: _t.indexOf('---- |'),
      );
      expect(_applied(_t, edit), _lines(['| ‸Name | Qty |', _tDelim, _tTea]));
      expect(edit.caretCell, const TableCellRef(0, 0));
    });
  });

  group('insert placement (AC15, R7, R8)', () {
    /// The plan as [planAttachmentInsert] makes it for the table's lines.
    AttachmentInsertPlan expected(
      String body,
      int? anchor, {
      bool daily = false,
      List<String>? headers,
    }) => planAttachmentInsert(
      body: body,
      anchorLine: anchor,
      lines: buildTable(
        columns: headers?.length ?? 3,
        rows: 2,
        headers: headers,
      ).split('\n'),
      daily: daily,
    );

    void same(
      String body,
      int? anchor, {
      bool daily = false,
      List<String>? headers,
      bool classifies = true,
    }) {
      final table = buildTable(
        columns: headers?.length ?? 3,
        rows: 2,
        headers: headers,
      );
      expect(table, isNotEmpty, reason: 'a table is built');
      final want = expected(body, anchor, daily: daily, headers: headers);
      final got = planTableInsert(
        body: body,
        anchorLine: anchor,
        daily: daily,
        columns: headers?.length ?? 3,
        rows: 2,
        headers: headers,
      );
      expect(
        (got.start, got.end, got.replacement),
        (want.start, want.end, want.replacement),
        reason: 'placement at $anchor',
      );
      final applied = body.replaceRange(got.start, got.end, got.replacement);
      if (classifies) {
        expect(
          tableTargetAt(applied, got.caret)?.cell,
          headers == null ? const TableCellRef(0, 0) : const TableCellRef(1, 0),
          reason: 'caret cell at $anchor',
        );
      }
      final tableStart = got.start + got.replacement.indexOf(table);
      expect(got.caret, greaterThan(tableStart), reason: 'caret in table');
      expect(
        applied.substring(got.caret - 2, got.caret),
        '| ',
        reason: 'caret at a cell text start at $anchor',
      );
    }

    test('an empty anchor line is replaced and the caret lands in the first header cell', () {
      const body = 'Intro\n\nOutro';
      final plan = planTableInsert(
        body: body,
        anchorLine: 1,
        daily: false,
        columns: 2,
        rows: 1,
      );
      expect(
        _mark(
          body.replaceRange(plan.start, plan.end, plan.replacement),
          plan.caret,
        ),
        'Intro\n\n| ‸    |     |\n| --- | --- |\n|     |     |\n\nOutro',
      );
      same(body, 1);
      same('Intro\n   \nOutro', 1);
    });

    test('mid paragraph the table goes after the anchor line and with names the caret lands in the first body cell', () {
      const body = 'One\nTwo';
      final plan = planTableInsert(
        body: body,
        anchorLine: 0,
        daily: false,
        columns: 2,
        rows: 1,
        headers: ['Name', 'Qty'],
      );
      expect(
        _mark(
          body.replaceRange(plan.start, plan.end, plan.replacement),
          plan.caret,
        ),
        'One\n\n| Name | Qty |\n| ---- | --- |\n| ‸     |     |\n\nTwo',
      );
      same('One\nTwo\nThree', 1);
      same('One\nTwo\nThree', 1, headers: ['a', 'b']);
    });

    test('an anchor in a table puts the new table after that table', () {
      const body =
          'Above\n\n| a   | b   |\n| --- | --- |\n| c   | d   |\nAfter';
      for (final anchor in [2, 3, 4]) {
        same(body, anchor);
        final plan = planTableInsert(
          body: body,
          anchorLine: anchor,
          daily: false,
          columns: 3,
          rows: 2,
        );
        expect(
          plan.start,
          greaterThanOrEqualTo(body.indexOf('| c   | d   |') + 13),
          reason: 'after the table',
        );
      }
    });

    test(
      'an anchor in a fence or frontmatter puts the table after the block',
      () {
        same('```\ncode\nmore\n```\nText', 1);
        same('```\nunclosed\ncode', 1, classifies: false);
        same('---\ntitle: Plan\n---\nBody', 1);
      },
    );

    test(
      'the table never goes into a note footer or a daily Topics footer',
      () {
        const note = 'Plan\n$topicsMarker\n[[Work~about]]\n';
        same(note, 2);
        same(note, 1);
        const daily = 'Morning\n$topicsMarker\n[[Work~about]]\n';
        same(daily, 2, daily: true);
        same(daily, 1, daily: true, headers: ['x']);
      },
    );

    test('with no caret the table goes at the end of the person section', () {
      same('Plan\nMore', null);
      same('Morning\n$topicsMarker\n[[Work~about]]\n', null, daily: true);
      same('', null);
    });

    test('text on the anchor line is never replaced', () {
      const body = 'Keep this selected text\nNext';
      final plan = planTableInsert(
        body: body,
        anchorLine: 0,
        daily: false,
        columns: 3,
        rows: 2,
      );
      expect(plan.end, plan.start, reason: 'nothing replaced');
      final out = body.replaceRange(plan.start, plan.end, plan.replacement);
      expect(out, startsWith('Keep this selected text\n\n|'));
      expect(out, endsWith('\n\nNext'));
      same(body, 0);
    });
  });

  group('graphemes (AC16, R6)', () {
    test('emoji sequences count as one character each for padding', () {
      const family = '👨‍👩‍👧';
      expect(
        normalizeTable(
          '| $family$family$family$family | x |\n|-|-|\n| ab | y |',
        ),
        _lines([
          '| $family$family$family$family | x   |',
          '| ---- | --- |',
          '| ab   | y   |',
        ]),
      );
    });

    test('wide characters count as one character each for padding', () {
      expect(
        normalizeTable('| 表格 | b |\n|-|-|\n| こんにちは | c |'),
        _lines(['| 表格    | b   |', '| ----- | --- |', '| こんにちは | c   |']),
      );
    });

    test(
      'combining marks and skin tones count as one character each for padding',
      () {
        const e = 'é';
        expect(
          normalizeTable('| $e$e$e$e | 👍🏽 |\n|-|-|\n| abc | d |'),
          _lines(['| $e$e$e$e | 👍🏽   |', '| ---- | --- |', '| abc  | d   |']),
        );
        expect(
          buildTable(columns: 1, rows: 1, headers: ['👍🏽']),
          _lines(['| 👍🏽   |', '| --- |', '|     |']),
        );
      },
    );
  });

  group('hygiene (AC17, TD1, D4)', () {
    test('table writer files import no flutter library and characters is a direct dependency', () {
      for (final path in [
        'lib/src/editor/table_edits.dart',
        'lib/src/editor/insert_table_form.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(
          source,
          isNot(contains("import 'package:flutter")),
          reason: path,
        );
        expect(
          source,
          isNot(contains("import 'package:flutter_test")),
          reason: path,
        );
      }
      for (final path in [
        'lib/src/editor/table_edits.dart',
        'lib/src/editor/insert_table_form.dart',
      ]) {
        final imports = RegExp(
          r'''^import\s+['"]([^'"]+)['"]''',
          multiLine: true,
        ).allMatches(File(path).readAsStringSync()).map((m) => m.group(1)!);
        for (final uri in imports) {
          expect(
            uri.startsWith('dart:math') ||
                uri == 'dart:ui' ||
                uri == 'package:characters/characters.dart' ||
                !uri.contains(':'),
            isTrue,
            reason: '$path imports $uri',
          );
        }
      }
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final deps = RegExp(
        r'^dependencies:\n((?:  .*\n|\s*\n|#.*\n)*)',
        multiLine: true,
      ).firstMatch(pubspec)!.group(1)!;
      expect(deps, contains(RegExp(r'^  characters:', multiLine: true)));
      final lock = File('pubspec.lock').readAsStringSync();
      expect(
        RegExp(
          r'^  characters:\n    dependency: "?([^"\n]+)"?',
          multiLine: true,
        ).firstMatch(lock)?.group(1),
        'direct main',
      );
    });
  });
}
