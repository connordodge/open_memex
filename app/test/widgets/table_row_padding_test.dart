// WI #329 (Spec #327 R19, R20, R20a, TD4; ledger L12, L24; ruling D3;
// design pack design/325-table-insert/packs/329.md, boards P1-P4): body-row
// padding in the desktop rendered table grid, and the reveal delta that
// follows from it.
// - A body row is its tallest cell's lines x L + H (30.95 one line, 53.90
//   two lines at text scale 1; scaled); the header band is unchanged.
// - Every cell's text sits H / 2 below its row top and H / 2 above its
//   bottom; `_Cell` draws at the layout's inset; a press in a body cell's
//   top or bottom inset band hits that cell (its text end, as the header
//   band's blank strips do).
// - Caret and selection rects, find highlights and excerpt cards follow.
// - Revealing a table changes its row height by the raw lines' height minus
//   the grid's: L - (n + 1) H for n one-line body rows. The revealed raw
//   lines are measured in the real field (the theme's even leading).
//
// Design numbers: L 22.95, H 8, c 8.1 at text scale 1, all scaled by the
// text scale (pack 329). Press points into the rendered grid come from the
// cell Keys' rects plus these numbers, so they land where the boards draw
// the text, not where any grid happens to put it.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart' hide TableCell;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/find_in_note.dart';
import 'package:open_memex_app/src/editor/markdown_table.dart';
import 'package:open_memex_app/src/editor/table_geometry.dart';
import 'package:open_memex_app/src/widgets/editor/card_rows.dart';
import 'package:open_memex_app/src/widgets/editor/line_boxes.dart';
import 'package:open_memex_app/src/widgets/editor/table_grid.dart';
import 'package:open_memex_app/src/widgets/find/find_highlights.dart';

import '../support/find_pump.dart';
import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';
import '../support/table_harness.dart';

// ------------------------------------------------------------ design numbers

/// L: one body line at text scale 1 (13.5 x 1.7).
const double _wi329L = 22.95;

/// H: the hidden delimiter line; the inset is H / 2 above and below.
const double _wi329H = 8;

/// c: a cell's left and right padding.
const double _wi329C = 8.1;

const double _wi329Eps = 0.01;

// ------------------------------------------------------------------ fixtures

const _wi329Intro = 'Intro line';
const _wi329Below = 'Below line';

/// Eight 9-letter words: wraps to two lines in the second column at the
/// desktop width and text scale 1 (a fixture guard checks it).
const _wi329Long =
    'aaaaaaaaa bbbbbbbbb ccccccccc ddddddddd '
    'eeeeeeeee fffffffff ggggggggg hhhhhhhhh';

/// A one-line header, a one-line body row, a wrapped body row (its second
/// cell) and a last one-line body row.
const _wi329Table =
    '| Title | Notes |\n'
    '|---|---|\n'
    '| Salt | one |\n'
    '| Letters | $_wi329Long |\n'
    '| Tide | two |';

/// One-line header and three one-line body rows (n = 3).
const _wi329Flat =
    '| Title | Author |\n|---|---|\n| a | b |\n| c | d |\n| e | f |';

/// The note: [table] as row 1 of segment 0, between two prose rows.
String _wi329Doc(String table) => '$_wi329Intro\n$table\n$_wi329Below';

/// The table row's first segment offset.
const _wi329TableStart = _wi329Intro.length + 1;

// ------------------------------------------------------------------- helpers

ParsedTable _wi329Parsed(String table) =>
    parseTable(table) ?? (throw TestFailure('fixture is not a table'));

/// Cell [col] of grid row [g] (0: the header) of [table], field offsets.
TableCell _wi329Cell(String table, int g, int col) {
  final t = _wi329Parsed(table);
  return (g == 0 ? t.header.cells : t.body[g - 1].cells)[col];
}

/// The global rect of the cell Key of grid row [g], column [col].
Rect _wi329CellRect(WidgetTester tester, int g, int col) =>
    tester.getRect(tableCell(0, 1, g, col));

/// The RichText of cell ([g], [col]).
Finder _wi329CellText(int g, int col) => find.descendant(
  of: tableCell(0, 1, g, col),
  matching: find.byType(RichText),
  matchRoot: true,
);

RenderParagraph _wi329Paragraph(WidgetTester tester, int g, int col) =>
    tester.renderObject<RenderParagraph>(_wi329CellText(g, col));

/// How many visual lines [p] laid its text out on.
int _wi329LineCount(RenderParagraph p) {
  final len = p.text.toPlainText().length;
  if (len == 0) return 1;
  final tops = <int>{
    for (final b in p.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: len),
      boxHeightStyle: ui.BoxHeightStyle.max,
    ))
      (b.top * 2).round(),
  };
  return tops.length;
}

/// Grid row [g]'s tallest cell's line count.
int _wi329Tallest(WidgetTester tester, int g, int columns) => [
  for (var col = 0; col < columns; col++)
    _wi329LineCount(_wi329Paragraph(tester, g, col)),
].reduce(math.max);

/// The grid's line boxes (field offsets of the table row).
LineBoxSource _wi329Boxes(WidgetTester tester) =>
    tableGridState(tester, 0, 1).lineBoxes() ??
    (throw TestFailure('the grid is not laid out'));

/// [local] (in [boxes]' box coordinates) in global coordinates.
Rect _wi329Global(LineBoxSource boxes, Rect local) => Rect.fromPoints(
  boxes.box.localToGlobal(local.topLeft),
  boxes.box.localToGlobal(local.bottomRight),
);

/// The grid seam's offset (field offsets) at global [point].
int _wi329SeamAt(WidgetTester tester, Offset point) {
  final boxes = _wi329Boxes(tester);
  return boxes.offsetAt(boxes.box.globalToLocal(point));
}

/// A mouse click at global [at], then a pump.
Future<void> _wi329Click(WidgetTester tester, Offset at) async {
  final mouse = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
  await tester.pump();
  await mouse.up();
  await tester.pump();
  // Let the double-click window pass, so nothing pending is left.
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 200));
}

/// The design metrics at text scale [scale] (pack 329), built at run time.
TableMetrics _wi329Metrics(double scale) => TableMetrics(
  lineHeight: _wi329L * scale,
  hiddenLineHeight: _wi329H * scale,
  cellPadding: _wi329C * scale,
  ruleThickness: 1,
);

void main() {
  holdFontFetches();

  setUpAll(() {
    _wi329Parsed(_wi329Table);
    _wi329Parsed(_wi329Flat);
  });

  // -------------------------------------------------------------------------
  // AC1: body-row heights (R19)
  // -------------------------------------------------------------------------
  group('body row heights (AC1)', () {
    for (final (name, scale) in [
      (
        'a one line body row is L plus H tall and a wrapped body row is its lines times L plus H at text scale 1',
        1.0,
      ),
      (
        'a one line body row is L plus H tall and a wrapped body row is its lines times L plus H at text scale 2',
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpTable(tester, _wi329Doc(_wi329Table), textScale: scale);
        expectTableRendered(0, 1);
        final t = _wi329Parsed(_wi329Table);
        final columns = t.columnCount;
        final grid = tester.getRect(tableGrid(0, 1));
        final l = _wi329L * scale;
        final h = _wi329H * scale;

        // Fixture: row 2 wraps (two lines at text scale 1), rows 1 and 3
        // are one line.
        expect(_wi329Tallest(tester, 1, columns), 1);
        expect(_wi329Tallest(tester, 3, columns), 1);
        final wrapped = _wi329Tallest(tester, 2, columns);
        expect(wrapped, scale == 1 ? 2 : greaterThan(1), reason: 'fixture');

        var top = grid.top;
        for (var g = 0; g <= t.body.length; g++) {
          final k = _wi329Tallest(tester, g, columns);
          final height = k * l + h;
          for (var col = 0; col < columns; col++) {
            final r = _wi329CellRect(tester, g, col);
            expect(
              r.top,
              moreOrLessEquals(top, epsilon: _wi329Eps),
              reason: 'row $g column $col top',
            );
            expect(
              r.height,
              moreOrLessEquals(height, epsilon: _wi329Eps),
              reason: 'row $g ($k lines) is $k L + H',
            );
          }
          top += height;
        }
        expect(grid.bottom, moreOrLessEquals(top, epsilon: _wi329Eps));
        if (scale == 1) {
          // Pack 329: 30.95 one line, 53.90 two lines; the band unchanged.
          expect(
            _wi329CellRect(tester, 0, 0).height,
            moreOrLessEquals(30.95, epsilon: _wi329Eps),
          );
          expect(
            _wi329CellRect(tester, 1, 0).height,
            moreOrLessEquals(30.95, epsilon: _wi329Eps),
          );
          expect(
            _wi329CellRect(tester, 2, 0).height,
            moreOrLessEquals(53.9, epsilon: _wi329Eps),
          );
          expect(
            grid.height,
            moreOrLessEquals(30.95 + 30.95 + 53.9 + 30.95, epsilon: _wi329Eps),
          );
        }
      }, variant: macOnly);
    }
  });

  // -------------------------------------------------------------------------
  // AC2: the inset (R19, R20)
  // -------------------------------------------------------------------------
  group('the cell inset (AC2)', () {
    for (final (name, scale) in [
      (
        'every cell draws its text H over 2 below its row top and its text ends H over 2 above the row bottom at text scale 1',
        1.0,
      ),
      (
        'every cell draws its text H over 2 below its row top and its text ends H over 2 above the row bottom at text scale 2',
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpTable(tester, _wi329Doc(_wi329Table), textScale: scale);
        expectTableRendered(0, 1);
        final t = _wi329Parsed(_wi329Table);
        final columns = t.columnCount;
        final inset = _wi329H / 2 * scale;
        for (var g = 0; g <= t.body.length; g++) {
          final k = _wi329Tallest(tester, g, columns);
          for (var col = 0; col < columns; col++) {
            final cell = _wi329CellRect(tester, g, col);
            final text = tester.getTopLeft(_wi329CellText(g, col));
            final where = 'cell ($g, $col) at scale $scale';
            expect(
              text.dx - cell.left,
              moreOrLessEquals(_wi329C * scale, epsilon: _wi329Eps),
              reason: '$where: c in from the left',
            );
            expect(
              text.dy - cell.top,
              moreOrLessEquals(inset, epsilon: _wi329Eps),
              reason: '$where: H / 2 down, header and body alike',
            );
            // The tallest cell's text block ends H / 2 above the bottom.
            expect(
              cell.bottom - (text.dy + k * _wi329L * scale),
              moreOrLessEquals(inset, epsilon: _wi329Eps),
              reason: '$where: H / 2 above the row bottom',
            );
          }
        }
      }, variant: macOnly);
    }
  });

  // -------------------------------------------------------------------------
  // AC3: a press in the inset band hits the cell (R20)
  // -------------------------------------------------------------------------
  group('a press in the inset band (AC3)', () {
    testWidgets(
      'a point in the top or bottom inset band of a body cell maps to that cell text end',
      (tester) async {
        await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        final t = _wi329Parsed(_wi329Table);
        final inset = _wi329H / 2;
        for (var g = 1; g <= t.body.length; g++) {
          for (var col = 0; col < t.columnCount; col++) {
            final cell = _wi329Cell(_wi329Table, g, col);
            final r = _wi329CellRect(tester, g, col);
            // Over the cell's first glyph.
            final x = r.left + _wi329C + 1;
            for (final y in [
              r.top + 0.5,
              r.top + inset - 0.5,
              r.bottom - inset + 0.5,
              r.bottom - 2,
            ]) {
              expect(
                _wi329SeamAt(tester, Offset(x, y)),
                cell.end,
                reason: 'row $g column $col, ${y - r.top} px into the row',
              );
            }
            // Just inside the text: its first glyph.
            expect(
              _wi329SeamAt(tester, Offset(x, r.top + inset + 2)),
              cell.start,
              reason: 'row $g column $col text top',
            );
          }
        }
      },
      variant: macOnly,
    );

    testWidgets(
      'a click in the top inset band of a body cell reveals the table with the caret at that cell text end',
      (tester) async {
        final body = await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        // `Salt`: body row 1, column 0; over its first glyph.
        final cell = _wi329Cell(_wi329Table, 1, 0);
        final r = _wi329CellRect(tester, 1, 0);
        await _wi329Click(tester, Offset(r.left + _wi329C + 1, r.top + 1.5));
        expectTableRevealed(0, 1);
        expect(
          body.selection(),
          TextSelection.collapsed(offset: _wi329TableStart + cell.end),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'a click in the bottom inset band of a body cell reveals the table with the caret at that cell text end',
      (tester) async {
        final body = await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        // `Tide`: the last body row (no rule), column 0.
        final cell = _wi329Cell(_wi329Table, 3, 0);
        final r = _wi329CellRect(tester, 3, 0);
        await _wi329Click(tester, Offset(r.left + _wi329C + 1, r.bottom - 1.5));
        expectTableRevealed(0, 1);
        expect(
          body.selection(),
          TextSelection.collapsed(offset: _wi329TableStart + cell.end),
        );
      },
      variant: macOnly,
    );
  });

  // -------------------------------------------------------------------------
  // AC4: caret, selection and find highlight rects on the inset text (R20)
  // -------------------------------------------------------------------------
  group('rects on the inset text (AC4)', () {
    testWidgets(
      'the caret and selection rects of a body cell sit on its inset text lines',
      (tester) async {
        await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        final t = _wi329Parsed(_wi329Table);
        final boxes = _wi329Boxes(tester);
        final inset = _wi329H / 2;
        for (var g = 1; g <= t.body.length; g++) {
          for (var col = 0; col < t.columnCount; col++) {
            final cell = _wi329Cell(_wi329Table, g, col);
            final r = _wi329CellRect(tester, g, col);
            final where = 'row $g column $col';
            final caret = _wi329Global(boxes, boxes.caretRect(cell.start));
            expect(
              caret.top,
              moreOrLessEquals(r.top + inset, epsilon: _wi329Eps),
              reason: '$where caret top',
            );
            expect(
              caret.height,
              moreOrLessEquals(_wi329L, epsilon: _wi329Eps),
              reason: '$where caret height',
            );
            final rects = boxes
                .boxesFor(TextRange(start: cell.start, end: cell.end))
                .map((b) => _wi329Global(boxes, b))
                .toList();
            expect(rects, isNotEmpty, reason: where);
            for (final (i, rect) in rects.indexed) {
              expect(
                rect.top,
                moreOrLessEquals(
                  r.top + inset + i * _wi329L,
                  epsilon: _wi329Eps,
                ),
                reason: '$where selection line $i top',
              );
              expect(
                rect.bottom,
                moreOrLessEquals(
                  r.top + inset + (i + 1) * _wi329L,
                  epsilon: _wi329Eps,
                ),
                reason: '$where selection line $i bottom',
              );
            }
          }
        }
        // The wrapped cell's second line: its caret one L lower.
        final long = _wi329Cell(_wi329Table, 2, 1);
        final r = _wi329CellRect(tester, 2, 1);
        final p = _wi329Paragraph(tester, 2, 1);
        final second =
            long.start +
            p.getPositionForOffset(Offset(0.5, 1.5 * p.size.height / 2)).offset;
        expect(second, greaterThan(long.start), reason: 'fixture: it wraps');
        expect(
          _wi329Global(boxes, boxes.caretRect(second)).top,
          moreOrLessEquals(r.top + inset + _wi329L, epsilon: _wi329Eps),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'the line boxes of the grid tile each padded body row from its top to its bottom',
      (tester) async {
        await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        final t = _wi329Parsed(_wi329Table);
        final boxes = _wi329Boxes(tester);
        final inset = _wi329H / 2;
        for (var g = 1; g <= t.body.length; g++) {
          final line = t.body[g - 1].line;
          final rows = [
            for (final l in boxes.lines)
              if (l.range.start >= line.start && l.range.start <= line.end)
                _wi329Global(boxes, Rect.fromLTRB(0, l.top, 0, l.bottom)),
          ];
          final r = _wi329CellRect(tester, g, 0);
          expect(rows, isNotEmpty, reason: 'row $g');
          expect(
            rows.first.top,
            moreOrLessEquals(r.top, epsilon: _wi329Eps),
            reason: 'row $g first line box takes in the top inset',
          );
          expect(
            rows.last.bottom,
            moreOrLessEquals(r.bottom, epsilon: _wi329Eps),
            reason: 'row $g last line box takes in the bottom inset',
          );
          if (rows.length > 1) {
            expect(
              rows.first.bottom,
              moreOrLessEquals(r.top + inset + _wi329L, epsilon: _wi329Eps),
              reason: 'row $g line 2 starts on the second text line',
            );
          }
        }
      },
      variant: macOnly,
    );

    testWidgets(
      'a find highlight in a body cell of an excerpt card table sits on the inset text',
      (tester) async {
        const text =
            'Intro rye\n| rye bread | B |\n| --- | --- |\n| big rye | x |\n';
        final tableRow = splitRows(
          text,
          atSegmentStart: true,
        ).indexWhere((spec) => spec.kind == RowKind.table);
        expect(tableRow, 1, reason: 'fixture: the table is card row 1');
        await pumpFind(
          tester,
          sources: const [
            FindSource(segment: 3, kind: FindSourceKind.card, text: text),
          ],
          query: 'rye',
          current: 1,
          child: const CardRows(text: text, segment: 3),
        );
        final grid = tester.getRect(find.byKey(const ValueKey('card-table-1')));
        Finder layer(int g, int c) => find.byWidgetPredicate(
          (w) =>
              w is FindParagraphHighlights &&
              w.layerKey == findCardGridHighlightsKey(3, tableRow, g, c),
        );
        expect(layer(1, 0), findsOneWidget);
        final band = _wi329L + _wi329H;
        // The header cell's layer: H / 2 down in the band, as before.
        expect(
          tester.getTopLeft(layer(0, 0)).dy - grid.top,
          moreOrLessEquals(_wi329H / 2, epsilon: _wi329Eps),
        );
        // The body cell's layer: H / 2 below its row top, on its text.
        final body = tester.getRect(layer(1, 0));
        expect(
          body.top - grid.top,
          moreOrLessEquals(band + _wi329H / 2, epsilon: _wi329Eps),
        );
        final paragraph = tester.getTopLeft(
          find.descendant(of: layer(1, 0), matching: find.byType(RichText)),
        );
        expect(paragraph.dy, moreOrLessEquals(body.top, epsilon: _wi329Eps));
        expect(
          paragraph.dx - grid.left,
          moreOrLessEquals(_wi329C, epsilon: _wi329Eps),
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC5: the reveal delta (R20a)
  // -------------------------------------------------------------------------
  group('the reveal delta (AC5)', () {
    for (final (name, scale) in [
      (
        'revealing a table of three one line body rows changes its row height by L minus 4H at text scale 1',
        1.0,
      ),
      (
        'revealing a table of three one line body rows changes its row height by L minus 4H at text scale 2',
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final body = await pumpTable(
          tester,
          _wi329Doc(_wi329Flat),
          textScale: scale,
        );
        expectTableRendered(0, 1);
        // The row below the table moves by the table row's height change.
        Finder below() => find.byKey(const Key('editor-row-0-2'));
        final grid = tester.getRect(tableGrid(0, 1));
        final belowBefore = tester.getTopLeft(below()).dy;
        expect(
          belowBefore,
          moreOrLessEquals(grid.bottom, epsilon: _wi329Eps),
          reason: 'the rendered table row is the grid',
        );

        // The caret enters the table: the raw lines show in the real field.
        await body.placeCaret(_wi329TableStart + 2);
        expectTableRevealed(0, 1);
        final field = tester.getRect(tableRowFieldOnstage(0, 1));
        // Five raw lines, each one real field line: L at this scale.
        expect(
          field.height / 5,
          moreOrLessEquals(_wi329L * scale, epsilon: 0.1 * scale),
          reason: 'the field lays a raw table line out L tall',
        );
        expect(field.top, moreOrLessEquals(grid.top, epsilon: _wi329Eps));

        final delta = tester.getTopLeft(below()).dy - belowBefore;
        expect(
          delta,
          moreOrLessEquals(field.height - grid.height, epsilon: 0.5 * scale),
          reason: 'raw lines height minus grid height',
        );
        // L - (n + 1) H with n = 3: -9.05 at text scale 1 (was +14.95).
        expect(
          delta,
          moreOrLessEquals(
            (_wi329L - 4 * _wi329H) * scale,
            epsilon: 0.5 * scale,
          ),
        );
        final layout = TableLayout(
          columnWidths: const [100, 100],
          headerLines: const [1, 1],
          bodyLines: const [
            [1, 1],
            [1, 1],
            [1, 1],
          ],
          metrics: _wi329Metrics(scale),
        );
        expect(
          delta,
          moreOrLessEquals(tableRevealDelta(layout), epsilon: 0.5 * scale),
          reason: 'tableRevealDelta predicts the measured change',
        );
        expect(
          grid.height,
          moreOrLessEquals(layout.height, epsilon: _wi329Eps),
        );
      }, variant: macOnly);
    }
  });

  group('the reveal delta of a wrapped table (AC5)', () {
    for (final (name, scale) in [
      (
        'revealing a table with a wrapped cell changes its row height by the raw lines height minus the grid height at text scale 1',
        1.0,
      ),
      (
        'revealing a table with a wrapped cell changes its row height by the raw lines height minus the grid height at text scale 2',
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final body = await pumpTable(
          tester,
          _wi329Doc(_wi329Table),
          textScale: scale,
        );
        expectTableRendered(0, 1);
        final l = _wi329L * scale;
        final grid = tester.getRect(tableGrid(0, 1));
        // The grid layout as rendered: its columns and each row's tallest
        // cell, measured from the cells.
        final columnWidths = [
          for (var col = 0; col < 2; col++)
            _wi329CellRect(tester, 0, col).width,
        ];
        final lines = [for (var g = 0; g < 4; g++) _wi329Tallest(tester, g, 2)];
        expect(
          [lines[0], lines[1], lines[3]],
          [1, 1, 1],
          reason: 'only the Letters row wraps in the grid: $lines',
        );
        expect(lines[2], greaterThan(1), reason: 'the Letters cell wraps');
        final layout = TableLayout(
          columnWidths: columnWidths,
          headerLines: const [1, 1],
          bodyLines: [
            for (final n in lines.skip(1)) [n, n],
          ],
          metrics: _wi329Metrics(scale),
        );
        expect(
          grid.height,
          moreOrLessEquals(layout.height, epsilon: _wi329Eps),
          reason: 'the layout is the rendered grid',
        );
        final belowBefore = tester
            .getTopLeft(find.byKey(const Key('editor-row-0-2')))
            .dy;

        await body.placeCaret(_wi329TableStart + 2);
        expectTableRevealed(0, 1);
        final field = tester.getRect(tableRowFieldOnstage(0, 1));
        final delta =
            tester.getTopLeft(find.byKey(const Key('editor-row-0-2'))).dy -
            belowBefore;
        expect(
          delta,
          moreOrLessEquals(field.height - grid.height, epsilon: 0.5 * scale),
        );

        // Each raw source line's visual lines in the real field.
        final state = tester.state<EditableTextState>(
          tableRowFieldOnstage(0, 1),
        );
        final text = state.textEditingValue.text;
        final render = state.renderEditable;
        final starts = <int>[0];
        for (var i = 0; i < text.length; i++) {
          if (text[i] == '\n') starts.add(i + 1);
        }
        expect(starts, hasLength(5), reason: 'header, delimiter, three rows');
        double top(int offset) =>
            render.getLocalRectForCaret(TextPosition(offset: offset)).top;
        final rawLines = [
          for (var i = 0; i < starts.length; i++)
            i + 1 < starts.length
                ? ((top(starts[i + 1]) - top(starts[i])) / l).round()
                : ((top(text.length) - top(starts[i])) / l).round() + 1,
        ];
        expect(
          rawLines.fold(0, (a, b) => a + b),
          (field.height / l).round(),
          reason: 'the counts tile the field: $rawLines',
        );
        expect(
          rawLines[3],
          greaterThan(1),
          reason: 'the Letters raw line wraps in the field too: $rawLines',
        );
        expect(
          delta,
          moreOrLessEquals(
            tableRevealDelta(layout, rawLines: rawLines),
            epsilon: 0.5 * scale,
          ),
          reason: 'tableRevealDelta with the wrapped raw lines is the measured change',
        );
        // The unwrapped estimate undercounts by the wrapped lines.
        expect(
          delta - tableRevealDelta(layout),
          moreOrLessEquals(
            (rawLines.fold(0, (a, b) => a + b) - 5) * l,
            epsilon: 0.5 * scale,
          ),
        );
      }, variant: macOnly);
    }
  });

  // -------------------------------------------------------------------------
  // AC6: offsets and cells (R20, D13)
  // -------------------------------------------------------------------------
  testWidgets(
    'every cell offset of a rendered table maps to a caret on its own cell inset text and back into that cell',
    (tester) async {
      await pumpTable(tester, _wi329Doc(_wi329Table));
      expectTableRendered(0, 1);
      final t = _wi329Parsed(_wi329Table);
      final boxes = _wi329Boxes(tester);
      final inset = _wi329H / 2;
      for (var g = 0; g <= t.body.length; g++) {
        for (var col = 0; col < t.columnCount; col++) {
          final cell = _wi329Cell(_wi329Table, g, col);
          final r = _wi329CellRect(tester, g, col);
          for (var at = cell.start; at <= cell.end; at++) {
            final caret = _wi329Global(boxes, boxes.caretRect(at));
            final where = 'offset $at in cell ($g, $col)';
            expect(
              caret.left,
              inInclusiveRange(r.left, r.right),
              reason: where,
            );
            expect(
              caret.top,
              greaterThanOrEqualTo(r.top + inset - _wi329Eps),
              reason: '$where: on the inset text',
            );
            expect(
              caret.bottom,
              lessThanOrEqualTo(r.bottom - inset + _wi329Eps),
              reason: '$where: above the bottom inset',
            );
            final back = boxes.offsetAt(boxes.box.globalToLocal(caret.center));
            expect(
              back,
              inInclusiveRange(cell.start, cell.end),
              reason: '$where maps back into its cell',
            );
          }
        }
      }
    },
    variant: macOnly,
  );

  // -------------------------------------------------------------------------
  // AC8: excerpt cards (R19)
  // -------------------------------------------------------------------------
  testWidgets(
    'an excerpt card renders its table with the padded body row heights',
    (tester) async {
      const table =
          '| Step | Note |\n|:--|:--|\n| Marker parser | ask |\n| Byte offsets | plain |';
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpFind(
        tester,
        bodyWidth: 736,
        child: const CardRows(text: 'Timings from the spike:\n$table'),
      );
      final grid = find.byKey(const ValueKey('card-table-1'));
      expect(grid, findsOneWidget);
      final size = tester.getSize(grid);
      final row = _wi329L + _wi329H;
      expect(size.height, moreOrLessEquals(row + 2 * row, epsilon: _wi329Eps));
      final state = tester.state<TableGridState>(grid);
      final boxes =
          state.lineBoxes() ?? (throw TestFailure('the card grid is laid out'));
      final origin = tester.getTopLeft(grid);
      final t = _wi329Parsed(table);
      for (var g = 1; g <= 2; g++) {
        final cell = t.body[g - 1].cells.first;
        final caret = _wi329Global(boxes, boxes.caretRect(cell.start));
        expect(
          caret.top - origin.dy,
          moreOrLessEquals(g * row + _wi329H / 2, epsilon: _wi329Eps),
          reason: 'body row $g text sits H / 2 below its row top',
        );
      }
    },
  );

  // -------------------------------------------------------------------------
  // AC9: reveal and hide keep the caret; clicks land where clicked (R20)
  // -------------------------------------------------------------------------
  group('the caret through reveal and hide (AC9)', () {
    testWidgets(
      'a click on the second text line of a wrapped body cell reveals the table with the caret at the clicked offset and hiding keeps it',
      (tester) async {
        final body = await pumpTable(tester, _wi329Doc(_wi329Table));
        expectTableRendered(0, 1);
        final long = _wi329Cell(_wi329Table, 2, 1);
        final p = _wi329Paragraph(tester, 2, 1);
        expect(_wi329LineCount(p), 2, reason: 'fixture: the cell wraps');
        final second = p
            .getPositionForOffset(Offset(0.5, 1.5 * p.size.height / 2))
            .offset;
        expect(second, greaterThan(0));
        // x over the second line's first glyph; y where the boards draw the
        // second text line's last pixels: H / 2 + 2 L - 1.5 below the row
        // top.
        final glyph = p
            .getBoxesForSelection(
              TextSelection(baseOffset: second, extentOffset: second + 1),
            )
            .single;
        final x = p.localToGlobal(Offset(glyph.left + 1, 0)).dx;
        final r = _wi329CellRect(tester, 2, 1);
        final y = r.top + _wi329H / 2 + 2 * _wi329L - 1.5;
        final offset = _wi329TableStart + long.start + second;

        await _wi329Click(tester, Offset(x, y));
        expectTableRevealed(0, 1);
        expect(body.selection(), TextSelection.collapsed(offset: offset));

        // Hide (focus leaves the segment), then show it again.
        await body.focusOutside();
        expectTableRendered(0, 1);
        expect(body.selection(), TextSelection.collapsed(offset: offset));
        await body.refocus();
        expectTableRevealed(0, 1);
        expect(body.selection(), TextSelection.collapsed(offset: offset));
      },
      variant: macOnly,
    );

    testWidgets(
      'click a revealed table row and the caret lands where clicked',
      (tester) async {
        final body = await pumpTable(tester, _wi329Doc(_wi329Table));
        await body.placeCaret(_wi329TableStart + 2);
        expectTableRevealed(0, 1);
        // `Salt` in body line 1: its `l`, through the revealed rows' seam.
        final offset = _wi329Doc(_wi329Table).indexOf('Salt') + 2;
        final boxes = body.segmentBoxes();
        final rect = boxes
            .boxesFor(TextRange(start: offset, end: offset + 1))
            .first;
        final at = boxes.box.localToGlobal(
          Offset(rect.left + math.min(2.0, rect.width / 4), rect.center.dy),
        );
        await _wi329Click(tester, at);
        expectTableRevealed(0, 1);
        expect(body.selection(), TextSelection.collapsed(offset: offset));
      },
      variant: macOnly,
    );
  });
}
