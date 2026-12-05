// WI #332 (Spec #327 R9-R14, TD3, TD7, TD10; ledger L7, L9, L10, L11, L17,
// L20, L21; ruling D3; design pack design/325-table-insert/packs/332.md,
// boards D3, D7, D8, D9): the desktop right-click `Insert Table…` item and
// the `Table ▸` submenu of table actions, over the real app and note editor
// (`wi147_drop_paste_harness.dart`: writable toggle, clipboard, spelling,
// palette) in live preview and Source mode.
//
// What the shared menu (#330, `EditorContextMenu`) shows is read from its
// `items` (Keys, separators, enabled, checked, submenu children) and, where
// order on screen matters, from the rendered rows. Expected table text and
// carets come from #328's `applyTableAction` / `tableTargetAt` (it owns
// every rule); a few literal tables pin the shape. The new-row flash (D9)
// is read from what the text segment paints (any draw in accentMark's RGB),
// over pumped durations, never wall time.
//
// Every test runs under macOS. Text is invented (public repo). Helpers carry
// the `_w332` prefix.
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout, kPrimaryButton, kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide TableCell;
import 'package:open_memex_app/src/editor/editor_rows.dart'
    show RowKind, SegmentEdit, SegmentSelection;
import 'package:open_memex_app/src/editor/table_edits.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';

import '../robots/segmented_editor_robot.dart'
    show fixtureDailyId, fixtureTopicId;
import '../support/app_harness.dart' show pumpFrames;
import '../support/attachment_input_fakes.dart' show fakePngBytes;
import '../support/daily_seed.dart';
import '../support/editor_rows_probe.dart';
import '../support/fake_spelling_service.dart';
import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';
import '../support/segment_editing_finder.dart';
import '../support/table_harness.dart'
    show expectTableRendered, expectTableRevealed;
import '../support/wi147_drop_paste_harness.dart';
import '../support/wi331_insert_table.dart';

// ------------------------------------------------------------------ keys

const _w332Insert = 'editor-menu-insert-table';
const _w332TableItem = 'editor-menu-table';
const _w332AddRowAbove = 'editor-menu-table-add-row-above';
const _w332AddRowBelow = 'editor-menu-table-add-row-below';
const _w332DeleteRow = 'editor-menu-table-delete-row';
const _w332AddColLeft = 'editor-menu-table-add-column-left';
const _w332AddColRight = 'editor-menu-table-add-column-right';
const _w332DeleteCol = 'editor-menu-table-delete-column';
const _w332Align = 'editor-menu-table-align';
const _w332AlignLeft = 'editor-menu-table-align-left';
const _w332AlignCenter = 'editor-menu-table-align-center';
const _w332AlignRight = 'editor-menu-table-align-right';
const _w332Sep = '---';

/// The Table submenu's shape on a body cell (R13): three groups.
const _w332TableShape = [
  _w332AddRowAbove,
  _w332AddRowBelow,
  _w332DeleteRow,
  _w332Sep,
  _w332AddColLeft,
  _w332AddColRight,
  _w332DeleteCol,
  _w332Sep,
  _w332Align,
];

/// The menu path (item Keys tapped in turn) of each action.
const Map<TableAction, List<String>> _w332Path = {
  TableAction.addRowAbove: [_w332TableItem, _w332AddRowAbove],
  TableAction.addRowBelow: [_w332TableItem, _w332AddRowBelow],
  TableAction.deleteRow: [_w332TableItem, _w332DeleteRow],
  TableAction.addColumnLeft: [_w332TableItem, _w332AddColLeft],
  TableAction.addColumnRight: [_w332TableItem, _w332AddColRight],
  TableAction.deleteColumn: [_w332TableItem, _w332DeleteCol],
  TableAction.alignLeft: [_w332TableItem, _w332Align, _w332AlignLeft],
  TableAction.alignCenter: [_w332TableItem, _w332Align, _w332AlignCenter],
  TableAction.alignRight: [_w332TableItem, _w332Align, _w332AlignRight],
};

// --------------------------------------------------------------- fixtures

/// A book list (pack 332's D7 table, shortened), not normalized: every
/// action re-pads it. The Status column is centred (`:---:`), Title is
/// `---`, Author is right-aligned (`---:`).
const _w332Body =
    'Intro line\n'
    '| Title | Author | Status |\n'
    '| --- | ---: | :---: |\n'
    '| Salt and Signal | M. Okafor | Reading |\n'
    '| The Quiet Archive | L. Brandt | Queued |\n'
    '| Low Tide Hours | T. Ishida | Done |\n'
    'Below line';

/// The offset in [_w332Body] (or [text]) just after the first [prefix].
int _w332After(String prefix, [String text = _w332Body]) {
  final i = text.indexOf(prefix);
  if (i < 0) throw ArgumentError('"$prefix" is not in the fixture');
  return i + prefix.length;
}

/// A caret inside `Queued` (`Que|ued`) on the The Quiet Archive line:
/// body row 2, the Status column.
final _w332Queued = _w332After('| The Quiet Archive | L. Brandt | Que');

/// A caret inside `Title` on the header line (row 0, column 0).
final _w332Title = _w332After('| Ti');

/// A caret on the delimiter line, in the Author column's dashes.
final _w332Delim = _w332After('| --- | -');

/// A one-column table.
const _w332OneColumn = 'Intro line\n| Only |\n| --- |\n| one |\nBelow line';

/// A fenced code block whose lines hold pipes: not a table (R11).
const _w332Fenced =
    'Intro line\n'
    '```\n'
    '| fake | pipes |\n'
    '| --- | --- |\n'
    '```\n'
    'Below line';

/// The pasteboard text every menu test starts with (so Paste shows).
const _w332Clip = 'clip';

// ------------------------------------------------------------- pumping

/// Pumps the app on [body] (`Planning notes`), opens it, puts [_w332Clip]
/// on the pasteboard, and (with [source]) switches to Source mode.
Future<Wi147Rig> _w332Pump(
  WidgetTester tester, {
  String body = _w332Body,
  bool source = false,
  FakeSpellingService? spelling,
}) async {
  final g = await wi147Pump(tester, body: body, spelling: spelling);
  await g.r.open();
  g.clipboard(text: _w332Clip);
  if (spelling != null) await g.settleSpelling();
  if (source) {
    await g.r.robot.toggleSource();
    expect(g.r.robot.sourceSurface, findsOneWidget, reason: 'Source mode');
  }
  expect(g.r.body, body, reason: 'fixture: the note body');
  return g;
}

/// The live preview text segment 0's text.
String _w332SegmentText(WidgetTester tester) =>
    segmentEditingAt(tester, 0).text;

/// The live preview text segment 0's selection.
TextSelection _w332Selection(WidgetTester tester) =>
    segmentEditingAt(tester, 0).selection;

/// The index of the live preview row holding segment offset [offset].
int _w332RowAt(WidgetTester tester, int offset) => wi331RowAt(tester, offset);

/// Focuses the live preview row holding segment [offset] with the caret
/// there (the table reveals), as a click there would.
Future<void> _w332CaretAt(WidgetTester tester, int offset) async {
  final host = rowsHostOf(tester);
  final row = _w332RowAt(tester, offset);
  await activateRow(
    tester,
    0,
    row,
    offset: offset - host.rowSpec(row)!.textStart,
  );
  await tester.pump(const Duration(seconds: 1));
  expect(_w332Selection(tester), TextSelection.collapsed(offset: offset));
}

/// A global point in the left quarter of the glyph at segment [offset] of
/// the segment's current layout (a rendered grid or a revealed row).
Offset _w332Glyph(WidgetTester tester, int offset) {
  final boxes =
      rowsHostOf(tester).lineBoxes() ??
      (throw TestFailure('segment 0 is not laid out'));
  final rects = boxes.boxesFor(TextRange(start: offset, end: offset + 1));
  if (rects.isEmpty) throw TestFailure('no glyph rect at $offset');
  final r = rects.first;
  return boxes.box.localToGlobal(
    Offset(r.left + (r.width / 4).clamp(0.0, 2.0), r.center.dy),
  );
}

/// A mouse click with [buttons] at global [at]; the mouse is removed after.
Future<void> _w332Click(
  WidgetTester tester,
  Offset at, {
  int buttons = kPrimaryButton,
}) async {
  final mouse = await tester.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
  );
  await tester.pump();
  await mouse.up();
  await tester.pump();
  await mouse.removePointer();
  await pumpFrames(tester);
}

/// A right click on the rendered grid at the glyph of segment [offset]:
/// the table must still be rendered (the caret elsewhere).
Future<void> _w332RightClickGrid(WidgetTester tester, int offset) async {
  final row = _w332RowAt(tester, offset);
  expectTableRendered(0, row, reason: 'the table is rendered before');
  await _w332Click(
    tester,
    _w332Glyph(tester, offset),
    buttons: kSecondaryButton,
  );
}

/// The global point of Source mode caret offset [offset] (its left edge,
/// line centre).
Offset _w332SourcePoint(Wi147Rig g, int offset) {
  final editable = g.tester
      .state<EditableTextState>(
        find.descendant(
          of: g.r.robot.sourceBody,
          matching: find.byType(EditableText),
          matchRoot: true,
        ),
      )
      .renderEditable;
  final rect = editable.getLocalRectForCaret(TextPosition(offset: offset));
  return editable.localToGlobal(Offset(rect.left, rect.center.dy));
}

/// The caret of Source mode at [offset], then a right click on it (keeps
/// it collapsed on macOS).
Future<void> _w332SourceRightClickAt(Wi147Rig g, int offset) async {
  await g.r.sourceCaret(offset);
  await g.rightClickAtCaret();
}

// ------------------------------------------------------------------ menu

final Finder _w332MenuFinder = find.byType(EditorContextMenu);

/// The one shared editor menu on screen.
EditorContextMenu _w332Menu(WidgetTester tester) {
  expect(_w332MenuFinder, findsOneWidget, reason: 'one shared editor menu');
  return tester.widget<EditorContextMenu>(_w332MenuFinder);
}

String _w332KeyOf(EditorMenuItem item) {
  final key = item.key;
  return key is ValueKey<String> ? key.value : '$key';
}

/// [items] as Keys, `---` for a separator.
List<String> _w332Shape(List<EditorMenuItem> items) => [
  for (final i in items) i.isSeparator ? _w332Sep : _w332KeyOf(i),
];

/// The shown menu's top-level shape.
List<String> _w332MenuShape(WidgetTester tester) =>
    _w332Shape(_w332Menu(tester).items);

/// The item keyed [key] anywhere in [items] (submenus included), or null.
EditorMenuItem? _w332Find(List<EditorMenuItem> items, String key) {
  for (final i in items) {
    if (!i.isSeparator && _w332KeyOf(i) == key) return i;
    final inner = _w332Find(i.children, key);
    if (inner != null) return inner;
  }
  return null;
}

/// The shown menu's item keyed [key] (submenus included); fails if absent.
EditorMenuItem _w332Item(WidgetTester tester, String key) =>
    _w332Find(_w332Menu(tester).items, key) ??
    (throw TestFailure('the menu has no item $key'));

/// Taps the rendered menu items keyed [path] in turn (submenus open on a
/// tap), then lets the chosen action run.
Future<void> _w332Choose(WidgetTester tester, List<String> path) async {
  for (final key in path) {
    final f = find.descendant(
      of: _w332MenuFinder,
      matching: find.byKey(Key(key)),
    );
    expect(f, findsOneWidget, reason: 'menu item $key shows');
    await tester.tap(f);
    await tester.pump();
    await tester.pump();
  }
  await pumpFrames(tester);
}

/// Closes the shown menu with Escape.
Future<void> _w332Escape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape, platform: 'macos');
  await pumpFrames(tester);
  expect(_w332MenuFinder, findsNothing, reason: 'Escape closed the menu');
}

Future<void> _w332Key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key, platform: 'macos');
  await tester.pump();
  await tester.pump();
}

/// The labels of the rendered menu rows: open panels left to right, each
/// panel's rows top to bottom.
List<String> _w332RenderedLabels(WidgetTester tester) {
  final entries = <(Offset, String)>[];
  for (final e
      in find
          .descendant(of: _w332MenuFinder, matching: find.byType(Text))
          .evaluate()) {
    final w = e.widget as Text;
    final box = e.renderObject! as RenderBox;
    entries.add((
      box.localToGlobal(Offset.zero),
      w.data ?? w.textSpan?.toPlainText() ?? '',
    ));
  }
  entries.sort((a, b) {
    // Labels in one panel share their left edge; panels open rightward.
    final dx = a.$1.dx.compareTo(b.$1.dx);
    return dx != 0 ? dx : a.$1.dy.compareTo(b.$1.dy);
  });
  return [for (final e in entries) e.$2];
}

// ------------------------------------------------------------ expected

/// #328's edit of [text] for [action] at [target] (the caret's cell).
TableEdit _w332Edit(String text, int target, TableAction action) {
  final edit = applyTableAction(text, target: target, action: action);
  expect(edit, isNotNull, reason: 'fixture: $action changes the table');
  return edit!;
}

String _w332Apply(String text, TableEdit e) =>
    text.replaceRange(e.start, e.end, e.replacement);

// --------------------------------------------------------------- flash

/// Whether [c] is accentMark's colour at any alpha above zero and no more
/// than accentMark's own (the caret is accent itself and the selection
/// fill accent at a higher alpha: neither is a flash).
bool _w332IsFlash(Color c) =>
    c.a > 0 &&
    c.a <= OmColors.accentMark.a + 0.001 &&
    (c.r - OmColors.accentMark.r).abs() < 0.002 &&
    (c.g - OmColors.accentMark.g).abs() < 0.002 &&
    (c.b - OmColors.accentMark.b).abs() < 0.002;

/// Every fill text segment 0 paints in accentMark's RGB: its rect (global)
/// and colour.
List<(Rect, Color)> _w332Flashes(WidgetTester tester) {
  final root = tester.renderObject<RenderBox>(find.byKey(textSegmentKey(0)));
  final origin = root.localToGlobal(Offset.zero);
  final canvas = TestRecordingCanvas();
  final context = TestRecordingPaintingContext(canvas);
  root.paint(context, Offset.zero);
  context.dispose();
  final out = <(Rect, Color)>[];
  for (final call in canvas.invocations) {
    final args = call.invocation.positionalArguments;
    final paint = args.whereType<Paint>().firstOrNull;
    if (paint == null || !_w332IsFlash(paint.color)) continue;
    final Rect? rect = switch (args.first) {
      final Rect r => r,
      final RRect r => r.outerRect,
      final Path p => p.getBounds(),
      _ => null,
    };
    // A row-wide fill, never a caret bar.
    if (rect == null || rect.width < 20) continue;
    out.add((rect.shift(origin), paint.color));
  }
  return out;
}

/// The global rect of the live preview line holding segment [offset]:
/// its caret rect's vertical extent.
Rect _w332LineRect(WidgetTester tester, int offset) =>
    segmentEditingAt(tester, 0).rectForOffset(offset);

/// Expects a flash on the line holding segment [lineOffset] only (none on
/// the lines holding [others]), in exactly accentMark when [exact].
void _w332ExpectFlashOn(
  WidgetTester tester,
  int lineOffset, {
  List<int> others = const [],
  bool exact = false,
  String? reason,
}) {
  final line = _w332LineRect(tester, lineOffset);
  final flashes = _w332Flashes(tester);
  final on = [
    for (final f in flashes)
      if (f.$1.top <= line.center.dy && f.$1.bottom >= line.center.dy) f,
  ];
  expect(on, isNotEmpty, reason: reason ?? 'the new row flashes');
  if (exact) {
    expect(
      on.any(
        // A recorded Paint keeps its colour as float32, so compare ARGB.
        (f) => f.$2.toARGB32() == OmColors.accentMark.toARGB32(),
      ),
      isTrue,
      reason: '${reason ?? 'the flash'} is accentMark itself',
    );
  }
  for (final o in others) {
    final y = _w332LineRect(tester, o).center.dy;
    expect(
      flashes.where((f) => f.$1.top <= y && f.$1.bottom >= y),
      isEmpty,
      reason: 'no flash on the line holding offset $o',
    );
  }
}

// ---------------------------------------------------------- assertions

/// Expects live preview to hold [text] with the caret at [caret], in the
/// focused, revealed table row; the note body got the same text.
void _w332ExpectLive(Wi147Rig g, String text, int caret) {
  final tester = g.tester;
  expect(_w332SegmentText(tester), text, reason: 'the segment text');
  expect(g.r.body, text, reason: 'the note body was reported');
  expect(
    _w332Selection(tester),
    TextSelection.collapsed(offset: caret),
    reason: 'the caret',
  );
  final row = _w332RowAt(tester, caret);
  final host = rowsHostOf(tester);
  expect(host.rowSpec(row)!.kind, RowKind.table, reason: 'a table row');
  expect(host.focusedRow, row, reason: 'the table row has focus');
  expectTableRevealed(0, row, reason: 'the table stays revealed');
}

/// The live preview caret row back in focus and the recorder coalesce
/// window passed, then one Cmd+Z.
Future<void> _w332UndoLive(WidgetTester tester) async {
  rowsHostOf(tester).widget.focusNode.requestFocus();
  await tester.pump(const Duration(seconds: 1));
  await tester.macCmdChord(LogicalKeyboardKey.keyZ);
  await pumpFrames(tester);
}

/// Focus in the Source field, the undo throttle passed, then one Cmd+Z.
Future<void> _w332UndoSource(Wi147Rig g) async {
  await g.tester.showKeyboard(g.r.robot.sourceBody);
  await g.tester.pump(const Duration(milliseconds: 600));
  await g.tester.macCmdChord(LogicalKeyboardKey.keyZ);
  await pumpFrames(g.tester);
}

void main() {
  holdFontFetches();

  test('fixture: the Below and Intro lines are not table lines', () {
    expect(tableTargetAt(_w332Body, _w332After('Below')), isNull);
    expect(tableTargetAt(_w332Body, 3), isNull);
    expect(
      tableTargetAt(_w332Body, _w332Queued)!.cell,
      const TableCellRef(2, 2),
    );
    expect(tableTargetAt(_w332Fenced, _w332After('| fa', _w332Fenced)), isNull);
  });

  // ------------------------------------------------- AC1: every path

  group('Insert Table first on every path (AC1)', () {
    testWidgets(
      'path 1 in live preview a right click on a plain word shows Insert Table then a separator then Cut Copy Paste',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332CaretAt(tester, 2);
        await g.rightClick(_w332Glyph(tester, _w332After('Below l')));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-cut',
          'editor-menu-copy',
          'editor-menu-paste',
        ]);
        expect(_w332Item(tester, _w332Insert).label, 'Insert Table…');
        expect(_w332Item(tester, _w332Insert).enabled, isTrue);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 1 in Source mode a right click on a plain word shows Insert Table then a separator then Cut Copy Paste',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        await g.r.sourceCaret(2);
        await g.rightClick(_w332SourcePoint(g, _w332After('Below l')));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-cut',
          'editor-menu-copy',
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 2 in live preview a flagged word outside a table shows the spelling items then a separator then Insert Table then the clipboard items',
      (tester) async {
        final body = 'Good teh day.\n$_w332Body';
        final g = await _w332Pump(
          tester,
          body: body,
          spelling: FakeSpellingService()
            ..misspell('teh', corrections: const ['zzz'])
            ..scriptGuesses('teh', const ['ten']),
        );
        await _w332CaretAt(tester, _w332After('Good te', body));
        await g.rightClickAtCaret();

        expect(_w332MenuShape(tester), [
          'editor-menu-guess-0',
          'editor-menu-learn-spelling',
          'editor-menu-ignore-spelling',
          _w332Sep,
          _w332Insert,
          _w332Sep,
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 2 in Source mode a flagged word outside a table shows the spelling items then a separator then Insert Table then the clipboard items',
      (tester) async {
        final body = 'Good teh day.\n$_w332Body';
        final g = await _w332Pump(
          tester,
          body: body,
          source: true,
          spelling: FakeSpellingService()
            ..misspell('teh', corrections: const ['zzz'])
            ..scriptGuesses('teh', const ['ten']),
        );
        await g.settleSpelling();
        await _w332SourceRightClickAt(g, _w332After('Good te', body));

        expect(_w332MenuShape(tester), [
          'editor-menu-guess-0',
          'editor-menu-learn-spelling',
          'editor-menu-ignore-spelling',
          _w332Sep,
          _w332Insert,
          _w332Sep,
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 3 a selection across rows whose extent is off the table shows Insert Table and no Table item',
      (tester) async {
        final g = await _w332Pump(tester);
        // Base inside the table, extent on the Below line.
        final extent = _w332After('Below li');
        await g.select(_w332Queued, extent);
        await g.rightClick(_w332Glyph(tester, _w332After('Below l')));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-copy',
          'editor-menu-cut',
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 4 in live preview the attach paste menu shows Insert Table then a separator then Paste',
      (tester) async {
        final g = await _w332Pump(tester);
        g.clipboard(png: fakePngBytes(12));
        await _w332CaretAt(tester, _w332After('Intro'));
        await g.rightClickAtCaret();

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 4 in Source mode the attach paste menu shows Insert Table then a separator then Paste',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        g.clipboard(png: fakePngBytes(12));
        await _w332SourceRightClickAt(g, _w332After('Intro'));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'path 5 a right click on a row without a field shows Insert Table then a separator then Cut Copy Paste',
      (tester) async {
        const body = '- alpha plain words\n- beta field row';
        final g = await _w332Pump(tester, body: body);
        await _w332CaretAt(tester, _w332After('beta', body));
        final (host, row) = (rowsHostOf(tester), _w332RowAt(tester, 3));
        expect(host.rowField(row), isNull, reason: 'fixture: no field');

        await g.rightClick(_w332Glyph(tester, _w332After('- alpha p', body)));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332Sep,
          'editor-menu-cut',
          'editor-menu-copy',
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'in live preview Insert Table from the right click opens the Insert table dialog and inserts after the right clicked line',
      (tester) async {
        const body = 'Alpha\nBeta\nGamma';
        final g = await _w332Pump(tester, body: body);
        // The caret starts on the LAST line, so neither the old caret nor
        // the no-caret fallback (the end of the note) is the clicked line.
        await _w332CaretAt(tester, _w332After('Gam', body));
        await g.rightClick(_w332Glyph(tester, _w332After('Be', body)));
        expect(_w332Menu(tester), isNotNull);

        await _w332Choose(tester, [_w332Insert]);
        expect(_w332MenuFinder, findsNothing, reason: 'the menu closed');
        expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog');
        await wi331PressInsert(tester);

        final want = wi331Expected(body, 1);
        expect(want.body, 'Alpha\nBeta\n\n$wi331D11\n\nGamma');
        expect(want.body, isNot(wi331Expected(body, null).body));
        expect(g.r.body, want.body);
      },
      variant: macOnly,
    );

    testWidgets(
      'in Source mode Insert Table from the right click opens the Insert table dialog and inserts after the right clicked line',
      (tester) async {
        const body = 'Alpha\nBeta\nGamma';
        final g = await _w332Pump(tester, body: body, source: true);
        // The caret starts on the LAST line (see the live preview test).
        await g.r.sourceCaret(_w332After('Gam', body));
        await g.rightClick(_w332SourcePoint(g, _w332After('Be', body)));

        await _w332Choose(tester, [_w332Insert]);
        expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'dialog');
        await wi331PressInsert(tester);

        final want = wi331Expected(body, 1);
        expect(want.body, 'Alpha\nBeta\n\n$wi331D11\n\nGamma');
        expect(want.body, isNot(wi331Expected(body, null).body));
        expect(g.r.robot.sourceText, want.body);
        expect(g.r.body, want.body);
        expect(
          g.r.sourceController.selection,
          TextSelection.collapsed(offset: want.caret),
        );
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------- AC2: in a table cell

  group('Table item in a table cell (AC2)', () {
    testWidgets(
      'a right click on the rendered grid shows Insert Table then Table then a separator then Paste and Select All',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
        final table = _w332Item(tester, _w332TableItem);
        expect(table.label, 'Table');
        expect(table.hasSubmenu, isTrue);
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click on a word of a revealed table line shows Insert Table then Table then a separator then Cut Copy Paste',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332CaretAt(tester, _w332Title);
        expectTableRevealed(0, _w332RowAt(tester, _w332Title));
        await g.rightClick(_w332Glyph(tester, _w332After('| Low T')));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-cut',
          'editor-menu-copy',
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click on a word of a Source mode table line shows Insert Table then Table then a separator then Cut Copy Paste',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        await g.r.sourceCaret(2);
        await g.rightClick(_w332SourcePoint(g, _w332After('| Low T')));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-cut',
          'editor-menu-copy',
          'editor-menu-paste',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'a selection across rows whose extent is on a table line shows the Table item',
      (tester) async {
        final g = await _w332Pump(tester);
        await g.select(2, _w332Queued);
        await g.rightClick(_w332Glyph(tester, _w332Queued - 2));

        expect(_w332MenuShape(tester), [
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-copy',
          'editor-menu-cut',
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'the rendered menu shows Insert Table and Table above the existing items in that order',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);

        expect(_w332RenderedLabels(tester), [
          'Insert Table…',
          'Table',
          'Paste',
          'Select All',
        ]);
        final insert = tester.getRect(find.byKey(const Key(_w332Insert)));
        final table = tester.getRect(find.byKey(const Key(_w332TableItem)));
        final paste = tester.getRect(
          find.byKey(const Key('editor-menu-paste')),
        );
        expect(insert.top, lessThan(table.top));
        expect(table.bottom, lessThan(paste.top - 4), reason: 'a separator');
        expect(
          find.descendant(
            of: find.byKey(const Key(_w332TableItem)),
            matching: find.byWidgetPredicate(
              (w) => w is Icon && w.icon == LucideIcons.chevronRight,
            ),
          ),
          findsOneWidget,
          reason: 'Table has a submenu chevron',
        );
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------- AC3: flagged word in a cell

  group('a flagged word in a table cell (AC3)', () {
    const body =
        'Intro line\n'
        '| Title | Status |\n'
        '| --- | --- |\n'
        '| Good teh day | Queued |\n'
        'Below line';

    FakeSpellingService spelling() => FakeSpellingService()
      ..misspell('teh', corrections: const ['zzz'])
      ..scriptGuesses('teh', const ['ten']);

    testWidgets(
      'in live preview the spelling items come first then a separator then Insert Table and Table then the clipboard items',
      (tester) async {
        final g = await _w332Pump(tester, body: body, spelling: spelling());
        await _w332CaretAt(tester, _w332After('Good te', body));
        await g.settleSpelling();
        await g.rightClickAtCaret();

        expect(_w332MenuShape(tester), [
          'editor-menu-guess-0',
          'editor-menu-learn-spelling',
          'editor-menu-ignore-spelling',
          _w332Sep,
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'in Source mode the spelling items come first then a separator then Insert Table and Table then the clipboard items',
      (tester) async {
        final g = await _w332Pump(
          tester,
          body: body,
          source: true,
          spelling: spelling(),
        );
        await g.settleSpelling();
        await _w332SourceRightClickAt(g, _w332After('Good te', body));

        expect(_w332MenuShape(tester), [
          'editor-menu-guess-0',
          'editor-menu-learn-spelling',
          'editor-menu-ignore-spelling',
          _w332Sep,
          _w332Insert,
          _w332TableItem,
          _w332Sep,
          'editor-menu-paste',
          'editor-menu-select-all',
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'a table action from the spelling menu acts on the flagged word cell',
      (tester) async {
        final g = await _w332Pump(
          tester,
          body: body,
          source: true,
          spelling: spelling(),
        );
        await g.settleSpelling();
        final at = _w332After('Good te', body);
        await _w332SourceRightClickAt(g, at);

        await _w332Choose(tester, _w332Path[TableAction.addRowBelow]!);

        final edit = _w332Edit(body, at, TableAction.addRowBelow);
        expect(g.r.robot.sourceText, _w332Apply(body, edit));
        expect(
          g.r.sourceController.selection,
          TextSelection.collapsed(offset: edit.caret),
        );
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------ AC4: the Table submenu

  group('the Table submenu (AC4)', () {
    testWidgets(
      'Table lists the row group the column group and Align Column with separators and Align lists Left Center Right',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);

        final table = _w332Item(tester, _w332TableItem);
        expect(_w332Shape(table.children), _w332TableShape);
        final labels = {
          for (final i in table.children)
            if (!i.isSeparator) _w332KeyOf(i): i.label,
        };
        expect(labels, {
          _w332AddRowAbove: 'Add Row Above',
          _w332AddRowBelow: 'Add Row Below',
          _w332DeleteRow: 'Delete Row',
          _w332AddColLeft: 'Add Column Left',
          _w332AddColRight: 'Add Column Right',
          _w332DeleteCol: 'Delete Column',
          _w332Align: 'Align Column',
        });
        final align = _w332Item(tester, _w332Align);
        expect(_w332Shape(align.children), [
          _w332AlignLeft,
          _w332AlignCenter,
          _w332AlignRight,
        ]);
        expect(
          [for (final i in align.children) i.label],
          ['Left', 'Center', 'Right'],
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'opening Table and Align Column draws the items in order with the centred column checked',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        await _w332Choose(tester, [_w332TableItem, _w332Align]);
        expect(_w332MenuFinder, findsOneWidget, reason: 'still open');

        expect(_w332RenderedLabels(tester), [
          'Insert Table…',
          'Table',
          'Paste',
          'Select All',
          'Add Row Above',
          'Add Row Below',
          'Delete Row',
          'Add Column Left',
          'Add Column Right',
          'Delete Column',
          'Align Column',
          'Left',
          'Center',
          'Right',
        ]);
        Finder check(String key) => find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byWidgetPredicate(
            (w) => w is Icon && w.icon == LucideIcons.check,
          ),
        );
        expect(check(_w332AlignCenter), findsOneWidget, reason: 'Center');
        expect(check(_w332AlignLeft), findsNothing);
        expect(check(_w332AlignRight), findsNothing);
      },
      variant: macOnly,
    );

    for (final (name, prefix, checked) in [
      ('a plain dashes column checks Left', '| Salt', _w332AlignLeft),
      (
        'a right aligned column checks Right',
        '| Salt and Signal | M. Ok',
        _w332AlignRight,
      ),
      (
        'a centred column checks Center',
        '| Salt and Signal | M. Okafor | Rea',
        _w332AlignCenter,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332After(prefix));

        final align = _w332Item(tester, _w332Align);
        expect(
          [
            for (final i in align.children)
              if (i.checked) _w332KeyOf(i),
          ],
          [checked],
        );
      }, variant: macOnly);
    }
  });

  // ------------------------------------------- AC5: disabled items

  group('disabled table items (AC5)', () {
    Map<String, bool> enabledOf(WidgetTester tester) => {
      for (final i in _w332Item(tester, _w332TableItem).children)
        if (!i.isSeparator) _w332KeyOf(i): i.enabled,
    };

    testWidgets(
      'on a header cell Add Row Above and Delete Row are disabled and the rest enabled',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Title);

        expect(enabledOf(tester), {
          _w332AddRowAbove: false,
          _w332AddRowBelow: true,
          _w332DeleteRow: false,
          _w332AddColLeft: true,
          _w332AddColRight: true,
          _w332DeleteCol: true,
          _w332Align: true,
        });
      },
      variant: macOnly,
    );

    testWidgets('on a body cell every table item is enabled', (tester) async {
      await _w332Pump(tester);
      await _w332RightClickGrid(tester, _w332Queued);

      expect(enabledOf(tester).values, everyElement(isTrue));
      expect(
        [for (final i in _w332Item(tester, _w332Align).children) i.enabled],
        [true, true, true],
      );
    }, variant: macOnly);

    testWidgets(
      'on the delimiter line in Source mode Add Row Above and Delete Row are disabled',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        await _w332SourceRightClickAt(g, _w332Delim);

        final enabled = enabledOf(tester);
        expect(enabled[_w332AddRowAbove], isFalse);
        expect(enabled[_w332DeleteRow], isFalse);
        expect(enabled[_w332AddRowBelow], isTrue);
      },
      variant: macOnly,
    );

    testWidgets('in a one column table Delete Column is disabled', (
      tester,
    ) async {
      final g = await _w332Pump(tester, body: _w332OneColumn, source: true);
      await _w332SourceRightClickAt(g, _w332After('| on', _w332OneColumn));

      final enabled = enabledOf(tester);
      expect(enabled[_w332DeleteCol], isFalse);
      expect(enabled[_w332DeleteRow], isTrue);
      expect(enabled[_w332AddColRight], isTrue);
    }, variant: macOnly);

    testWidgets(
      'a tap on the disabled Add Row Above changes nothing and keeps the menu open',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Title);
        await _w332Choose(tester, [_w332TableItem]);
        final item = find.byKey(const Key(_w332AddRowAbove));
        expect(item, findsOneWidget);
        final color = tester
            .renderObject<RenderParagraph>(
              find.descendant(
                of: item,
                matching: find.text('Add Row Above', findRichText: true),
              ),
            )
            .text
            .style
            ?.color;
        expect(color, OmColors.fg3, reason: 'drawn disabled');
        g.r.bodyChanges.clear();

        await tester.tap(item);
        await pumpFrames(tester);

        expect(_w332MenuFinder, findsOneWidget, reason: 'the menu stays');
        expect(g.r.body, _w332Body);
        expect(g.r.bodyChanges, isEmpty);
      },
      variant: macOnly,
    );
  });

  // -------------------------------- AC6: grid right click acts on its cell

  group('grid right click (AC6)', () {
    testWidgets(
      'a right click on a rendered cell moves the caret into it and reveals the table before the menu',
      (tester) async {
        await _w332Pump(tester);
        final row = _w332RowAt(tester, _w332Queued);
        expectTableRendered(0, row);
        final mouse = await tester.startGesture(
          _w332Glyph(tester, _w332Queued),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await tester.pump();
        await tester.pump();
        expectTableRevealed(0, row, reason: 'revealed on the press');
        expect(
          _w332Selection(tester),
          TextSelection.collapsed(offset: _w332Queued),
        );
        expect(_w332MenuFinder, findsNothing, reason: 'no menu yet');

        await mouse.up();
        await tester.pump();
        await mouse.removePointer();
        await pumpFrames(tester);

        expect(_w332Item(tester, _w332TableItem).enabled, isTrue);
        expectTableRevealed(0, row);
      },
      variant: macOnly,
    );

    testWidgets(
      'an action from a rendered grid right click acts on the clicked cell',
      (tester) async {
        final g = await _w332Pump(tester);
        final at = _w332After('| Low Tide Hours | T. Ish');
        await _w332RightClickGrid(tester, at);

        await _w332Choose(tester, _w332Path[TableAction.deleteColumn]!);

        final edit = _w332Edit(_w332Body, at, TableAction.deleteColumn);
        expect(edit.caretCell, const TableCellRef(3, 0));
        _w332ExpectLive(g, _w332Apply(_w332Body, edit), edit.caret);
      },
      variant: macOnly,
    );
  });

  // ------------------------------ AC7: Add Row Below in live preview

  group('Add Row Below in live preview (AC7)', () {
    testWidgets(
      'Add Row Below on a body cell writes the normalized table with the new row below and the caret in its clicked column cell',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);

        await _w332Choose(tester, _w332Path[TableAction.addRowBelow]!);

        final edit = _w332Edit(_w332Body, _w332Queued, TableAction.addRowBelow);
        final want = _w332Apply(_w332Body, edit);
        expect(
          want,
          'Intro line\n'
          '| Title             | Author    | Status  |\n'
          '| ----------------- | --------: | :-----: |\n'
          '| Salt and Signal   | M. Okafor | Reading |\n'
          '| The Quiet Archive | L. Brandt | Queued  |\n'
          '|                   |           |         |\n'
          '| Low Tide Hours    | T. Ishida | Done    |\n'
          'Below line',
          reason: 'fixture: #328 normalizes and adds the row below',
        );
        expect(edit.caretCell, const TableCellRef(3, 2));
        _w332ExpectLive(g, want, edit.caret);
        expect(_w332MenuFinder, findsNothing, reason: 'the menu closed');
      },
      variant: macOnly,
    );

    testWidgets(
      'after Add Row Below the new row flashes accentMark and only the new row',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        expect(_w332Flashes(tester), isEmpty, reason: 'no flash before');

        final f = find.descendant(
          of: _w332MenuFinder,
          matching: find.byKey(const Key(_w332TableItem)),
        );
        await tester.tap(f);
        await tester.pump();
        await tester.tap(find.byKey(const Key(_w332AddRowBelow)));
        await tester.pump();
        await tester.pump();

        final edit = _w332Edit(_w332Body, _w332Queued, TableAction.addRowBelow);
        final text = _w332Apply(_w332Body, edit);
        expect(_w332SegmentText(tester), text);
        // The new row is the line holding the caret.
        _w332ExpectFlashOn(
          tester,
          edit.caret,
          others: [
            _w332After('| The Quiet', text),
            _w332After('| Low Tide', text),
          ],
          exact: true,
        );
        await pumpFrames(tester);
      },
      variant: macOnly,
    );

    testWidgets(
      'the new row flash still shows at 500 ms and is gone by one second',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        await tester.tap(
          find.descendant(
            of: _w332MenuFinder,
            matching: find.byKey(const Key(_w332TableItem)),
          ),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key(_w332AddRowBelow)));
        await tester.pump();

        final edit = _w332Edit(_w332Body, _w332Queued, TableAction.addRowBelow);
        await tester.pump(const Duration(milliseconds: 500));
        _w332ExpectFlashOn(tester, edit.caret, reason: 'flashing at 500 ms');

        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(_w332Flashes(tester), isEmpty, reason: 'gone at one second');
        expect(_w332SegmentText(tester), _w332Apply(_w332Body, edit));
      },
      variant: macOnly,
    );

    testWidgets('Add Row Below on the header cell adds the first body row', (
      tester,
    ) async {
      final g = await _w332Pump(tester);
      await _w332RightClickGrid(tester, _w332Title);

      await _w332Choose(tester, _w332Path[TableAction.addRowBelow]!);

      final edit = _w332Edit(_w332Body, _w332Title, TableAction.addRowBelow);
      expect(edit.caretCell, const TableCellRef(1, 0));
      _w332ExpectLive(g, _w332Apply(_w332Body, edit), edit.caret);
    }, variant: macOnly);
  });

  // ------------------ AC8: every other action in live preview, one undo

  group('actions in live preview (AC8)', () {
    for (final (name, action) in [
      (
        'Add Row Above in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.addRowAbove,
      ),
      (
        'Add Row Below in live preview is one undo step that restores table and caret',
        TableAction.addRowBelow,
      ),
      (
        'Delete Row in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.deleteRow,
      ),
      (
        'Add Column Left in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.addColumnLeft,
      ),
      (
        'Add Column Right in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.addColumnRight,
      ),
      (
        'Delete Column in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.deleteColumn,
      ),
      (
        'Align Left in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.alignLeft,
      ),
      (
        'Align Center in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.alignCenter,
      ),
      (
        'Align Right in live preview gives the writer text and caret and one Cmd Z restores table and caret',
        TableAction.alignRight,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final g = await _w332Pump(tester);
        await _w332CaretAt(tester, _w332Queued);
        await g.rightClickAtCaret();
        g.r.bodyChanges.clear();

        await _w332Choose(tester, _w332Path[action]!);

        final edit = _w332Edit(_w332Body, _w332Queued, action);
        final want = _w332Apply(_w332Body, edit);
        _w332ExpectLive(g, want, edit.caret);
        expect(g.r.bodyChanges, [want], reason: 'one edit reported once');

        await _w332UndoLive(tester);
        expect(_w332SegmentText(tester), _w332Body, reason: 'one undo');
        expect(g.r.body, _w332Body);
        expect(
          _w332Selection(tester),
          TextSelection.collapsed(offset: _w332Queued),
          reason: 'the caret is back where the right click put it',
        );
      }, variant: macOnly);
    }

    testWidgets('Add Row Above flashes the new row above the clicked row', (
      tester,
    ) async {
      final g = await _w332Pump(tester);
      await _w332CaretAt(tester, _w332Queued);
      await g.rightClickAtCaret();
      await tester.tap(
        find.descendant(
          of: _w332MenuFinder,
          matching: find.byKey(const Key(_w332TableItem)),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key(_w332AddRowAbove)));
      await tester.pump();
      await tester.pump();

      final edit = _w332Edit(_w332Body, _w332Queued, TableAction.addRowAbove);
      final text = _w332Apply(_w332Body, edit);
      _w332ExpectFlashOn(
        tester,
        edit.caret,
        others: [_w332After('| The Quiet', text)],
        exact: true,
      );
      await pumpFrames(tester);
    }, variant: macOnly);

    testWidgets('Delete Row and Align Center flash nothing', (tester) async {
      final g = await _w332Pump(tester);
      await _w332CaretAt(tester, _w332Queued);
      await g.rightClickAtCaret();
      await _w332Choose(tester, _w332Path[TableAction.deleteRow]!);
      expect(_w332Flashes(tester), isEmpty, reason: 'Delete Row');

      final text = _w332SegmentText(tester);
      // Delete Row re-pads the Title column, so find the row by its last cell.
      final at = text.indexOf('Done') + 2;
      await _w332CaretAt(tester, at);
      await g.rightClickAtCaret();
      await _w332Choose(tester, _w332Path[TableAction.alignCenter]!);
      expect(_w332Flashes(tester), isEmpty, reason: 'Align Center');
    }, variant: macOnly);

    testWidgets(
      'an action that changes nothing makes no edit and no undo step',
      (tester) async {
        final normal = normalizeTable(
          '| Title | Status |\n| --- | :---: |\n| Salt | Queued |',
        );
        final body = 'Intro line\n$normal\nBelow line';
        final at = body.indexOf('Queued') + 3;
        expect(
          applyTableAction(body, target: at, action: TableAction.alignCenter),
          isNull,
          reason: 'fixture: the column is already centred and normalized',
        );
        final g = await _w332Pump(tester, body: body);
        // A typed edit first: Cmd+Z must undo it, not a no-op step.
        await _w332CaretAt(tester, _w332After('Below line', body));
        await g.r.robot.typeChars('s');
        await tester.pump(const Duration(seconds: 1));
        final typed = '${body}s';
        expect(_w332SegmentText(tester), typed);

        await _w332CaretAt(tester, at);
        await g.rightClickAtCaret();
        g.r.bodyChanges.clear();
        await _w332Choose(tester, _w332Path[TableAction.alignCenter]!);

        expect(_w332SegmentText(tester), typed, reason: 'no edit');
        expect(g.r.bodyChanges, isEmpty, reason: 'nothing reported');
        await _w332UndoLive(tester);
        expect(_w332SegmentText(tester), body, reason: 'undo undid the typing');
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------------ AC9: Source mode

  group('actions in Source mode (AC9)', () {
    for (final (name, action) in [
      (
        'Add Row Above in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.addRowAbove,
      ),
      (
        'Add Row Below in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.addRowBelow,
      ),
      (
        'Delete Row in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.deleteRow,
      ),
      (
        'Add Column Left in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.addColumnLeft,
      ),
      (
        'Add Column Right in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.addColumnRight,
      ),
      (
        'Delete Column in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.deleteColumn,
      ),
      (
        'Align Left in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.alignLeft,
      ),
      (
        'Align Center in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.alignCenter,
      ),
      (
        'Align Right in Source mode gives the writer text and caret is one undo step and saves',
        TableAction.alignRight,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final g = await _w332Pump(tester, source: true);
        await g.r.sourceCaret(_w332Queued);
        await tester.pump(const Duration(milliseconds: 600));
        await g.rightClickAtCaret();
        g.r.bodyChanges.clear();

        await _w332Choose(tester, _w332Path[action]!);

        final edit = _w332Edit(_w332Body, _w332Queued, action);
        final want = _w332Apply(_w332Body, edit);
        expect(g.r.robot.sourceText, want, reason: 'the Source text');
        expect(g.r.body, want, reason: 'reported to the editor');
        expect(g.r.bodyChanges, [want], reason: 'reported once');
        expect(
          g.r.sourceController.selection,
          TextSelection.collapsed(offset: edit.caret),
          reason: 'the caret',
        );

        await g.r.robot.waitForSave();
        final updates = g.r.robot.updates;
        expect(updates, isNotEmpty, reason: 'the note saved');
        expect(updates.last.stdinBody, startsWith(want), reason: 'saved text');

        await _w332UndoSource(g);
        expect(g.r.robot.sourceText, _w332Body, reason: 'one undo step');
        expect(g.r.body, _w332Body);
        expect(
          g.r.sourceController.selection,
          TextSelection.collapsed(offset: _w332Queued),
          reason: 'the caret is back',
        );
      }, variant: macOnly);
    }
  });

  // ------------- AC1 with nothing to copy, cut or paste (verify pins)

  group(
    'an empty clipboard and a collapsed caret still offer Insert Table',
    () {
      testWidgets(
        'with an empty clipboard a right click in an empty note in live preview shows only Insert Table',
        (tester) async {
          final g = await _w332Pump(tester, body: '');
          g.clipboard();
          await g.rightClick(rowRectOf(tester, 0, 0).center);

          expect(_w332MenuShape(tester), [_w332Insert]);
        },
        variant: macOnly,
      );

      testWidgets(
        'with an empty clipboard a right click in an empty note in Source mode shows only Insert Table',
        (tester) async {
          final g = await _w332Pump(tester, body: '', source: true);
          g.clipboard();
          await g.rightClick(_w332SourcePoint(g, 0));

          expect(_w332MenuShape(tester), [_w332Insert]);
        },
        variant: macOnly,
      );

      testWidgets(
        'with an empty clipboard a right click on a blank row shows only Insert Table',
        (tester) async {
          const body = '- alpha\n\n- beta';
          final g = await _w332Pump(tester, body: body);
          final row = _w332RowAt(tester, 8);
          expect(rowTextOf(tester, 0, row), '', reason: 'fixture: a blank row');
          expect(rowsHostOf(tester).rowField(row), isNull, reason: 'no field');
          g.clipboard();
          await g.rightClick(rowRectOf(tester, 0, row).center);

          expect(_w332MenuShape(tester), [_w332Insert]);
        },
        variant: macOnly,
      );

      testWidgets(
        'with an empty clipboard a right click in an empty note on a read only vault opens no menu',
        (tester) async {
          final g = await _w332Pump(tester, body: '');
          await g.setWritable(false);
          g.clipboard();
          await g.rightClick(rowRectOf(tester, 0, 0).center);

          expect(_w332MenuFinder, findsNothing);
          expect(find.byKey(const Key(_w332Insert)), findsNothing);
        },
        variant: macOnly,
      );
    },
  );

  // ----------------------------- AC10: where table items never show

  group('no table items where nothing can be written (AC10)', () {
    testWidgets(
      'on a read only vault a right click in a table cell shows no Insert Table and no Table',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        expect(
          _w332Item(tester, _w332Insert).enabled,
          isTrue,
          reason: 'control',
        );
        await _w332Escape(tester);

        await g.setWritable(false);
        await _w332CaretAt(tester, _w332Title);
        await g.rightClick(_w332Glyph(tester, _w332After('| Low T')));

        expect(_w332Menu(tester).items, isNotEmpty, reason: 'a menu opened');
        expect(find.byKey(const Key(_w332Insert)), findsNothing);
        expect(find.byKey(const Key(_w332TableItem)), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a read only vault in Source mode a right click on a table line shows no table items',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        await g.r.sourceCaret(2);
        await g.rightClick(_w332SourcePoint(g, _w332After('| Low T')));
        expect(
          _w332Item(tester, _w332TableItem).enabled,
          isTrue,
          reason: 'control',
        );
        await _w332Escape(tester);

        await g.setWritable(false);
        await g.rightClick(_w332SourcePoint(g, _w332After('| Salt a')));

        expect(_w332Menu(tester).items, isNotEmpty, reason: 'a menu opened');
        expect(find.byKey(const Key(_w332Insert)), findsNothing);
        expect(find.byKey(const Key(_w332TableItem)), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click on the table of an excerpt card shows no table items',
      (tester) async {
        const table =
            '| Step | Note |\n'
            '| --- | --- |\n'
            '| Marker parser | open |';
        final g = await wi147Pump(
          tester,
          topicBody: 'Intro line\n![[2026-09-05#^w332a]]\nOutro line\n',
        );
        g.r.h.db.seedBlock(fixtureDailyId, 'w332a', ord: 3, text: table);
        await g.r.open(fixtureTopicId);
        g.clipboard(text: _w332Clip);
        final grid = find.byKey(const Key('card-table-0'));
        expect(grid, findsOneWidget, reason: 'fixture: the card table');

        // Control: the note text itself offers Insert Table.
        await _w332CaretAt(tester, 2);
        await g.rightClick(_w332Glyph(tester, 6));
        expect(
          _w332Item(tester, _w332Insert).enabled,
          isTrue,
          reason: 'control',
        );
        await _w332Escape(tester);

        final marker = find.descendant(
          of: grid,
          matching: find.text('Marker parser', findRichText: true),
        );
        final at = marker.evaluate().isEmpty
            ? tester.getCenter(grid)
            : tester.getTopLeft(marker.first) + const Offset(4, 4);
        await g.rightClick(at);

        // A card is drawn text with no field, so it opens no editor menu at
        // all today; whatever a card opens must never carry table items.
        expect(find.byKey(const Key(_w332Insert)), findsNothing);
        expect(find.byKey(const Key(_w332TableItem)), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'in live preview a pipe line inside a code fence shows Insert Table and no Table',
      (tester) async {
        final g = await _w332Pump(tester, body: _w332Fenced);
        final at = _w332After('| fa', _w332Fenced);
        await _w332CaretAt(tester, at);
        await g.rightClickAtCaret();

        expect(_w332MenuShape(tester).first, _w332Insert);
        expect(find.byKey(const Key(_w332TableItem)), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'in Source mode a pipe line inside a code fence shows Insert Table and no Table',
      (tester) async {
        final g = await _w332Pump(tester, body: _w332Fenced, source: true);
        await _w332SourceRightClickAt(g, _w332After('| fa', _w332Fenced));

        expect(_w332MenuShape(tester).first, _w332Insert);
        expect(find.byKey(const Key(_w332TableItem)), findsNothing);
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------------ AC11: keyboard

  group('keyboard (AC11)', () {
    testWidgets(
      'arrows reach Table and Align Column and Return chooses Right',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);

        await _w332Key(tester, LogicalKeyboardKey.arrowDown); // Insert Table
        await _w332Key(tester, LogicalKeyboardKey.arrowDown); // Table
        await _w332Key(tester, LogicalKeyboardKey.arrowRight); // opens it
        expect(
          find.byKey(const Key(_w332AddRowAbove)),
          findsOneWidget,
          reason: 'Right opened Table',
        );
        for (var i = 0; i < 6; i++) {
          await _w332Key(tester, LogicalKeyboardKey.arrowDown);
        }
        await _w332Key(tester, LogicalKeyboardKey.enter); // opens Align
        expect(
          find.byKey(const Key(_w332AlignLeft)),
          findsOneWidget,
          reason: 'Return opened Align Column',
        );
        await _w332Key(tester, LogicalKeyboardKey.arrowDown); // Center
        await _w332Key(tester, LogicalKeyboardKey.arrowDown); // Right
        await _w332Key(tester, LogicalKeyboardKey.enter);
        await pumpFrames(tester);

        final edit = _w332Edit(_w332Body, _w332Queued, TableAction.alignRight);
        _w332ExpectLive(g, _w332Apply(_w332Body, edit), edit.caret);
        expect(_w332MenuFinder, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'on a header cell Right on Table highlights Add Row Below and Return adds the first body row',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Title);

        await _w332Key(tester, LogicalKeyboardKey.arrowDown);
        await _w332Key(tester, LogicalKeyboardKey.arrowDown);
        await _w332Key(tester, LogicalKeyboardKey.arrowRight);
        await _w332Key(tester, LogicalKeyboardKey.enter);
        await pumpFrames(tester);

        final edit = _w332Edit(_w332Body, _w332Title, TableAction.addRowBelow);
        _w332ExpectLive(g, _w332Apply(_w332Body, edit), edit.caret);
      },
      variant: macOnly,
    );

    testWidgets(
      'Left closes Align Column and Escape closes Table without changing the note',
      (tester) async {
        final g = await _w332Pump(tester, source: true);
        await _w332SourceRightClickAt(g, _w332Queued);
        g.r.bodyChanges.clear();

        await _w332Key(tester, LogicalKeyboardKey.arrowDown);
        await _w332Key(tester, LogicalKeyboardKey.arrowDown);
        await _w332Key(tester, LogicalKeyboardKey.enter); // Return opens Table
        expect(find.byKey(const Key(_w332AddRowAbove)), findsOneWidget);
        await _w332Key(tester, LogicalKeyboardKey.arrowUp); // wraps to Align
        await _w332Key(tester, LogicalKeyboardKey.arrowRight);
        expect(find.byKey(const Key(_w332AlignLeft)), findsOneWidget);

        await _w332Key(tester, LogicalKeyboardKey.arrowLeft);
        expect(find.byKey(const Key(_w332AlignLeft)), findsNothing);
        expect(find.byKey(const Key(_w332AddRowAbove)), findsOneWidget);
        await _w332Key(tester, LogicalKeyboardKey.escape);
        expect(find.byKey(const Key(_w332AddRowAbove)), findsNothing);
        expect(_w332MenuFinder, findsOneWidget, reason: 'the menu stays');

        expect(g.r.robot.sourceText, _w332Body);
        expect(g.r.bodyChanges, isEmpty);
      },
      variant: macOnly,
    );
  });

  // --------------------- verify pins: flash timing and a table at offset 0

  group('flash contracts and a table at the note start (verify pins)', () {
    /// Right clicks the rendered grid at [_w332Queued], chooses Add Row Below
    /// and pumps one frame (the flash starts at about zero elapsed).
    Future<TableEdit> addRowBelowFromGrid(WidgetTester tester) async {
      await _w332Pump(tester);
      await _w332RightClickGrid(tester, _w332Queued);
      await tester.tap(
        find.descendant(
          of: _w332MenuFinder,
          matching: find.byKey(const Key(_w332TableItem)),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key(_w332AddRowBelow)));
      await tester.pump();
      return _w332Edit(_w332Body, _w332Queued, TableAction.addRowBelow);
    }

    /// The alpha of the flash fill across the line holding [offset].
    double flashAlpha(WidgetTester tester, int offset) {
      final line = _w332LineRect(tester, offset);
      final on = [
        for (final f in _w332Flashes(tester))
          if (f.$1.top <= line.center.dy && f.$1.bottom >= line.center.dy)
            f.$2.a,
      ];
      expect(on, isNotEmpty, reason: 'the line holding $offset flashes');
      return on.first;
    }

    testWidgets(
      'the new row flash holds full accentMark at 300 ms and is about half faded at 500 ms',
      (tester) async {
        final edit = await addRowBelowFromGrid(tester);
        final full = OmColors.accentMark.a;

        await tester.pump(const Duration(milliseconds: 300));
        expect(
          flashAlpha(tester, edit.caret),
          closeTo(full, 0.001),
          reason: 'held at full strength before 400 ms',
        );

        await tester.pump(const Duration(milliseconds: 200));
        expect(
          flashAlpha(tester, edit.caret),
          closeTo(full * 0.5, full * 0.06),
          reason: 'half way down a fade from 400 ms to 600 ms',
        );

        await tester.pump(const Duration(milliseconds: 50));
        expect(
          flashAlpha(tester, edit.caret),
          closeTo(full * 0.25, full * 0.06),
          reason: 'a quarter left at 550 ms',
        );
        await pumpFrames(tester);
      },
      variant: macOnly,
    );

    testWidgets('the new row flash is gone by 610 ms', (tester) async {
      final edit = await addRowBelowFromGrid(tester);
      await tester.pump(const Duration(milliseconds: 590));
      expect(
        flashAlpha(tester, edit.caret),
        closeTo(0, 0.1 * OmColors.accentMark.a),
        reason: 'nearly faded out at 590 ms',
      );

      await tester.pump(const Duration(milliseconds: 20));
      expect(_w332Flashes(tester), isEmpty, reason: 'gone at 610 ms');
      await pumpFrames(tester);
    }, variant: macOnly);

    testWidgets('typing in the flashing row ends the flash at once', (
      tester,
    ) async {
      final edit = await addRowBelowFromGrid(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(flashAlpha(tester, edit.caret), greaterThan(0));

      segmentEditingAt(tester, 0).applyEdit(
        SegmentEdit(
          start: edit.caret,
          end: edit.caret,
          replacement: 'x',
          selection: SegmentSelection.collapsed(edit.caret + 1),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(_w332Flashes(tester), isEmpty, reason: 'the text changed');
      await pumpFrames(tester);
    }, variant: macOnly);

    testWidgets(
      'a second Add Row Below during the first flash flashes the newer row for a fresh 600 ms',
      (tester) async {
        final g = await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        await _w332Choose(tester, _w332Path[TableAction.addRowBelow]!);
        final first = _w332Edit(
          _w332Body,
          _w332Queued,
          TableAction.addRowBelow,
        );
        final text1 = _w332Apply(_w332Body, first);
        await tester.pump(const Duration(milliseconds: 100));

        await _w332CaretAt(tester, first.caret);
        await g.rightClickAtCaret();
        await tester.tap(
          find.descendant(
            of: _w332MenuFinder,
            matching: find.byKey(const Key(_w332TableItem)),
          ),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key(_w332AddRowBelow)));
        await tester.pump();
        final second = _w332Edit(text1, first.caret, TableAction.addRowBelow);
        final text2 = _w332Apply(text1, second);
        expect(_w332SegmentText(tester), text2);

        await tester.pump(const Duration(milliseconds: 500));
        _w332ExpectFlashOn(
          tester,
          second.caret,
          others: [_w332After('| The Quiet', text2)],
          reason: 'still flashing 500 ms after the second action',
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(_w332Flashes(tester), isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'the Source Undo override is not enabled where no field Undo sits below it so Cmd+Z falls through',
      (tester) async {
        await _w332Pump(tester, source: true);
        // The Listener the body's Actions wraps: inside the override's
        // scope, outside the text field and its own Undo.
        final outside = tester.element(
          find
              .descendant(
                of: find.byKey(const Key('editor-body')),
                matching: find.byType(Listener),
              )
              .first,
        );
        const intent = UndoTextIntent(SelectionChangedCause.keyboard);

        expect(
          Actions.maybeFind<UndoTextIntent>(outside),
          isNotNull,
          reason: 'fixture: the Source override is the Undo found here',
        );
        expect(
          Actions.handler<UndoTextIntent>(outside, intent),
          isNull,
          reason: 'no field Undo to run: not enabled, the key is not eaten',
        );
      },
      variant: macOnly,
    );

    const startBody =
        '| Title | Author |\n'
        '| --- | --- |\n'
        '| Salt | M. Okafor |';

    testWidgets(
      'a caret at offset 0 of a table that starts the note shows Table in live preview',
      (tester) async {
        final g = await _w332Pump(tester, body: startBody);
        await _w332CaretAt(tester, 0);
        await g.rightClickAtCaret();

        expect(_w332MenuShape(tester), contains(_w332TableItem));
      },
      variant: macOnly,
    );

    testWidgets(
      'a caret at offset 0 of a table that starts the note shows Table in Source mode',
      (tester) async {
        final g = await _w332Pump(tester, body: startBody, source: true);
        await _w332SourceRightClickAt(g, 0);

        expect(_w332MenuShape(tester), contains(_w332TableItem));
      },
      variant: macOnly,
    );
  });

  // -------------------------------- AC12: caret test after an action

  group('caret on a revealed table row after an action (AC12)', () {
    testWidgets(
      'click a revealed table row after Add Row Below and the caret lands where clicked',
      (tester) async {
        await _w332Pump(tester);
        await _w332RightClickGrid(tester, _w332Queued);
        await _w332Choose(tester, _w332Path[TableAction.addRowBelow]!);
        final edit = _w332Edit(_w332Body, _w332Queued, TableAction.addRowBelow);
        final text = _w332Apply(_w332Body, edit);
        expect(_w332SegmentText(tester), text);
        final row = _w332RowAt(tester, edit.caret);
        expectTableRevealed(0, row);
        await tester.pump(
          kDoubleTapTimeout + const Duration(milliseconds: 200),
        );

        final target = _w332After('| Low Tide H', text);
        await _w332Click(tester, _w332Glyph(tester, target));

        expect(_w332Selection(tester), TextSelection.collapsed(offset: target));
        expect(rowsHostOf(tester).focusedRow, row);
        expectTableRevealed(0, row);
      },
      variant: macOnly,
    );
  });
}
