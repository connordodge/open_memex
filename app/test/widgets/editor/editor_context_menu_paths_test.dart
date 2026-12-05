// WI #330 (Spec #327 TD10, R14, L20, L21; ruling D2; Spec #197 R21 and
// ruling D14): every editor right-click path opens the shared
// [EditorContextMenu] with the items, order, enabled state and actions it
// shows today, in live preview and in Source mode:
// 1. the field's own menu (macOS: Cut, Copy, Paste);
// 2. SpellingMenu (guesses or a grammar issue, Learn / Ignore, then the
//    clipboard group Copy, Cut, Paste, Select All);
// 3. the rendered-grid / multi-row selection menu (Copy and Cut only over a
//    selection, then Paste, Select All);
// 4. the attach-paste menu (the field's items with Paste enabled);
// 5. the menu of a row without a field (Cut, Copy, Paste; no Select All on
//    macOS).
// And a right click on a rendered grid still puts the caret at the pressed
// offset and reveals the table before the menu opens (AC6).
//
// Item Keys (stable, for robot tests): `editor-menu-cut`, `-copy`, `-paste`,
// `-select-all`, `-guess-<i>`, `-no-guesses`, `-learn-spelling`,
// `-ignore-spelling`, `-grammar-description`, `-correction-<i>`,
// `-ignore-grammar`. Labels are read top to bottom from the shared menu's
// `Text` widgets. Every test runs under macOS. Text is invented (public
// repo); helpers carry the `_p330` prefix.
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDesktopTextSelectionToolbar;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout, kPrimaryButton, kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide TableCell;
import 'package:open_memex_app/src/editor/segment_selection.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart'
    show SegmentSelection;
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';

import '../../support/app_harness.dart' show pumpFrames;
import '../../support/attachment_input_fakes.dart' show fakePngBytes;
import '../../support/fake_spelling_service.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mac_editing.dart';
import '../../support/table_harness.dart';
import '../../support/wi147_drop_paste_harness.dart';
import '../../support/wi438_spelling_menu.dart';

// ------------------------------------------------------------------ menu

final Finder _p330Menu = find.byType(EditorContextMenu);

Finder _p330Item(String key) =>
    find.descendant(of: _p330Menu, matching: find.byKey(Key(key)));

/// The shared menu's labels, top to bottom.
List<String> _p330Labels(WidgetTester tester) {
  final entries = <(Offset, String)>[];
  for (final e
      in find
          .descendant(of: _p330Menu, matching: find.byType(Text))
          .evaluate()) {
    final w = e.widget as Text;
    final box = e.renderObject! as RenderBox;
    entries.add((
      box.localToGlobal(Offset.zero),
      w.data ?? w.textSpan?.toPlainText() ?? '',
    ));
  }
  entries.sort((a, b) {
    final dy = a.$1.dy.compareTo(b.$1.dy);
    return dy != 0 ? dy : a.$1.dx.compareTo(b.$1.dx);
  });
  return [for (final e in entries) e.$2];
}

/// Expects the one shared menu on screen (and no stock toolbar) to show
/// exactly [items] (Key, label) in that order, each enabled unless its Key
/// is in [disabled].
void _p330ExpectMenu(
  WidgetTester tester,
  List<(String, String)> items, {
  Set<String> disabled = const {},
}) {
  expect(_p330Menu, findsOneWidget, reason: 'the shared editor menu shows');
  expect(
    find.byType(CupertinoDesktopTextSelectionToolbar),
    findsNothing,
    reason: 'no stock toolbar beside or instead of it',
  );
  expect(_p330Labels(tester), [for (final i in items) i.$2]);
  var top = double.negativeInfinity;
  for (final (key, label) in items) {
    final item = _p330Item(key);
    expect(item, findsOneWidget, reason: 'Key $key');
    final text = find.descendant(
      of: item,
      matching: find.text(label, findRichText: true),
    );
    expect(text, findsOneWidget, reason: '$key reads $label');
    final rect = tester.getRect(item);
    expect(rect.top, greaterThan(top), reason: '$key comes after the last');
    top = rect.top;
    final color = tester.renderObject<RenderParagraph>(text).text.style?.color;
    expect(
      color,
      disabled.contains(key) ? OmColors.fg3 : OmColors.fg0,
      reason: '$key enabled state',
    );
  }
}

/// Taps the shared menu's item [key] and lets its action run.
Future<void> _p330Choose(WidgetTester tester, String key) async {
  expect(_p330Item(key), findsOneWidget, reason: 'Key $key');
  await tester.tap(_p330Item(key));
  await pumpFrames(tester);
}

// WI #332 (R11): on a writable vault Insert Table... leads every path (after
// the spelling items on SpellingMenu), then a separator.
const _p330InsertTable = ('editor-menu-insert-table', 'Insert Table\u2026');
const _p330Cut = ('editor-menu-cut', 'Cut');
const _p330Copy = ('editor-menu-copy', 'Copy');
const _p330Paste = ('editor-menu-paste', 'Paste');
const _p330SelectAll = ('editor-menu-select-all', 'Select All');
const _p330Learn = ('editor-menu-learn-spelling', 'Learn Spelling');
const _p330IgnoreSpelling = ('editor-menu-ignore-spelling', 'Ignore Spelling');
const _p330IgnoreGrammar = ('editor-menu-ignore-grammar', 'Ignore Grammar');

// --------------------------------------------------------------- fixtures

const _p330Plain = 'Plain words here.';
const _p330Prose = 'Good teh day.';
const _p330Grammar = 'He go home.';
const _p330IdleRow = '- alpha plain words';
const _p330FieldRow = '- beta field row';

FakeSpellingService _p330Guesses(List<String> guesses) => FakeSpellingService()
  ..misspell('teh', corrections: const ['zzz'])
  ..scriptGuesses('teh', guesses);

// ------------------------------------------------------------ table pump

const _p330Intro = 'Intro line';
const _p330Header = '| Step | Notes |';
const _p330Delim = '| --- | --- |';
const _p330Row1 = '| Marker parser | done |';
const _p330Row2 = '| Table reveal | open |';
const _p330Below = 'Below line';
const _p330Table =
    '$_p330Intro\n$_p330Header\n$_p330Delim\n$_p330Row1\n$_p330Row2\n'
    '$_p330Below';

int _p330At(String needle, {int plus = 0}) {
  final i = _p330Table.indexOf(needle);
  if (i < 0) throw ArgumentError('$needle is not in the fixture');
  return i + plus;
}

/// A global point in the left quarter of the glyph at segment [offset] of
/// the segment's current layout.
Offset _p330Glyph(TableBody b, int offset) {
  final boxes = b.segmentBoxes();
  final rects = boxes.boxesFor(TextRange(start: offset, end: offset + 1));
  if (rects.isEmpty) throw TestFailure('no glyph rect at $offset');
  final r = rects.first;
  return boxes.box.localToGlobal(
    Offset(r.left + math.min(2.0, r.width / 4), r.center.dy),
  );
}

Future<(TableBody, MacClipboard)> _p330PumpTable(WidgetTester tester) async {
  final clip = MacClipboard.install(tester, initial: 'clip');
  final b = await pumpTable(tester, _p330Table);
  await tester.pump();
  expectTableRendered(0, 1, reason: 'the table starts rendered');
  return (b, clip);
}

Future<void> _p330Click(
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
  await tester.pumpAndSettle();
}

void main() {
  holdFontFetches();

  // -------------------------------------------- path 1: the field own menu

  group('path 1 the field own menu (AC1)', () {
    testWidgets(
      'a right click on a plain word in a live preview row opens the shared menu with Cut Copy and Paste and Copy copies the word',
      (tester) async {
        final m = await wi438Pump(tester, body: _p330Plain);
        await m.focus(_p330Plain);
        await m.rightClickWord(_p330Plain, 'words');

        _p330ExpectMenu(tester, [
          _p330InsertTable,
          _p330Cut,
          _p330Copy,
          _p330Paste,
        ]);
        await _p330Choose(tester, 'editor-menu-copy');
        expect(m.clip.text, 'words');
        expect(_p330Menu, findsNothing, reason: 'the item closed the menu');
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click on a plain word in Source mode opens the shared menu with Cut Copy and Paste and Cut cuts the word',
      (tester) async {
        final m = await wi438Pump(tester, body: _p330Plain, source: true);
        await m.focus(_p330Plain);
        await m.rightClickWord(_p330Plain, 'words');

        _p330ExpectMenu(tester, [
          _p330InsertTable,
          _p330Cut,
          _p330Copy,
          _p330Paste,
        ]);
        await _p330Choose(tester, 'editor-menu-cut');
        expect(m.clip.text, 'words');
        expect(m.body, contains('Plain  here.'));
        expect(_p330Menu, findsNothing);
      },
      variant: macOnly,
    );
  });

  // ----------------------------------------------- path 2: SpellingMenu

  group('path 2 the spelling menu (AC1)', () {
    testWidgets(
      'a caret in a flagged word opens the shared menu with its guesses Learn and Ignore Spelling then Paste and Select All',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: _p330Prose,
          spelling: _p330Guesses(const ['ten', 'the']),
        );
        await m.openAtCaret(_p330Prose, 'teh');

        _p330ExpectMenu(tester, [
          ('editor-menu-guess-0', 'ten'),
          ('editor-menu-guess-1', 'the'),
          _p330Learn,
          _p330IgnoreSpelling,
          _p330InsertTable,
          _p330Paste,
          _p330SelectAll,
        ]);
        await _p330Choose(tester, 'editor-menu-guess-1');
        expect(m.body, 'Good the day.');
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click on a flagged word selects it and the shared menu adds Copy and Cut before Paste',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: '$_p330Prose Tail',
          spelling: _p330Guesses(const ['ten']),
        );
        await m.placeCaret(_p330Prose, '$_p330Prose Tail'.length);
        await m.rightClickWord(_p330Prose, 'teh');

        _p330ExpectMenu(tester, [
          ('editor-menu-guess-0', 'ten'),
          _p330Learn,
          _p330IgnoreSpelling,
          _p330InsertTable,
          _p330Copy,
          _p330Cut,
          _p330Paste,
          _p330SelectAll,
        ]);
        await _p330Choose(tester, 'editor-menu-copy');
        expect(m.clip.text, 'teh');
      },
      variant: macOnly,
    );

    testWidgets(
      'with no guesses the shared menu leads with a disabled No Guesses Found and Learn Spelling learns the word',
      (tester) async {
        final actions = Wi438Actions(result: true);
        final m = await wi438Pump(
          tester,
          body: _p330Prose,
          spelling: _p330Guesses(const []),
          actions: actions,
        );
        await m.openAtCaret(_p330Prose, 'teh');

        _p330ExpectMenu(
          tester,
          [
            ('editor-menu-no-guesses', 'No Guesses Found'),
            _p330Learn,
            _p330IgnoreSpelling,
            _p330InsertTable,
            _p330Paste,
            _p330SelectAll,
          ],
          disabled: const {'editor-menu-no-guesses'},
        );
        await tester.tap(_p330Item('editor-menu-no-guesses'));
        await pumpFrames(tester);
        expect(_p330Menu, findsOneWidget, reason: 'a disabled item stays');
        expect(m.body, _p330Prose);

        await _p330Choose(tester, 'editor-menu-learn-spelling');
        expect(actions.learned, ['teh']);
        expect(_p330Menu, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'a grammar issue opens the shared menu with its disabled description its correction and Ignore Grammar',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: _p330Grammar,
          spelling: FakeSpellingService()
            ..flagGrammar(
              'go',
              description: 'Use goes here',
              corrections: const ['goes'],
            ),
        );
        await m.openAtCaret(_p330Grammar, 'go');

        _p330ExpectMenu(
          tester,
          [
            ('editor-menu-grammar-description', 'Use goes here'),
            ('editor-menu-correction-0', 'goes'),
            _p330IgnoreGrammar,
            _p330InsertTable,
            _p330Paste,
            _p330SelectAll,
          ],
          disabled: const {'editor-menu-grammar-description'},
        );
        await _p330Choose(tester, 'editor-menu-correction-0');
        expect(m.body, 'He goes home.');
      },
      variant: macOnly,
    );

    testWidgets(
      'in Source mode a caret in a flagged word opens the shared menu and a guess replaces the word',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: _p330Prose,
          source: true,
          spelling: _p330Guesses(const ['ten', 'the']),
        );
        await m.openAtCaret(_p330Prose, 'teh');

        _p330ExpectMenu(tester, [
          ('editor-menu-guess-0', 'ten'),
          ('editor-menu-guess-1', 'the'),
          _p330Learn,
          _p330IgnoreSpelling,
          _p330InsertTable,
          _p330Paste,
          _p330SelectAll,
        ]);
        await _p330Choose(tester, 'editor-menu-guess-0');
        expect(m.body, contains('Good ten day.'));
      },
      variant: macOnly,
    );

    testWidgets(
      'in Source mode Ignore Spelling from the shared menu clears the flag',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: _p330Prose,
          source: true,
          spelling: _p330Guesses(const ['ten']),
        );
        await m.openAtCaret(_p330Prose, 'teh');
        expect(_p330Item('editor-menu-ignore-spelling'), findsOneWidget);
        await _p330Choose(tester, 'editor-menu-ignore-spelling');
        await m.e.advance(const Duration(seconds: 1));
        expect(m.spans(_p330Prose), isEmpty, reason: 'teh is ignored');
      },
      variant: macOnly,
    );
  });

  // -------------------------------- path 3: the grid / multi-row menu

  group('path 3 the rendered grid and multi row menu (AC1)', () {
    testWidgets(
      'a right click on a rendered cell opens the shared menu with Paste and Select All and Select All selects the segment',
      (tester) async {
        final (b, _) = await _p330PumpTable(tester);
        await _p330Click(
          tester,
          _p330Glyph(b, _p330At('parser', plus: 2)),
          buttons: kSecondaryButton,
        );

        _p330ExpectMenu(tester, [_p330Paste, _p330SelectAll]);
        await _p330Choose(tester, 'editor-menu-select-all');
        expect(
          b.selection(),
          const TextSelection(baseOffset: 0, extentOffset: _p330Table.length),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'a right click over a selection across rows opens the shared menu with Copy Cut Paste and Select All and Copy copies the range',
      (tester) async {
        final (b, clip) = await _p330PumpTable(tester);
        final extent = _p330At(_p330Below, plus: 4);
        await b.select(TextSelection(baseOffset: 2, extentOffset: extent));
        await _p330Click(
          tester,
          _p330Glyph(b, _p330At(_p330Below, plus: 2)),
          buttons: kSecondaryButton,
        );

        _p330ExpectMenu(tester, [
          _p330Copy,
          _p330Cut,
          _p330Paste,
          _p330SelectAll,
        ]);
        await _p330Choose(tester, 'editor-menu-copy');
        expect(
          clip.text,
          copyText(
            _p330Table,
            SegmentSelection(baseOffset: 2, extentOffset: extent),
          ),
        );
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------ path 4: attach-paste menu

  group('path 4 the attach paste menu (AC1)', () {
    testWidgets(
      'an image right click at a live preview caret opens the shared menu with Paste only and Paste attaches it once',
      (tester) async {
        final g = await wi147Pump(tester);
        await g.r.open();
        g.clipboard(png: fakePngBytes(12));
        await g.r.caretAfter('Review the draft');
        await g.rightClickAtCaret();

        _p330ExpectMenu(tester, [_p330InsertTable, _p330Paste]);
        await _p330Choose(tester, 'editor-menu-paste');
        await g.r.releaseAll();
        expect(g.r.attachments.addBytesCalls, hasLength(1));
        expect(_p330Menu, findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'an image right click over a live preview selection opens the shared menu with Cut Copy and Paste and Cut cuts it',
      (tester) async {
        final g = await wi147Pump(tester);
        await g.r.open();
        g.clipboard(png: fakePngBytes(12));
        await g.r.caretAfter('Review the draft');
        await g.select(0, 6);
        await g.rightClick(g.caretPoint(3));

        _p330ExpectMenu(tester, [
          _p330InsertTable,
          _p330Cut,
          _p330Copy,
          _p330Paste,
        ]);
        await _p330Choose(tester, 'editor-menu-cut');
        expect(g.clip.text, 'Review');
        expect(g.body, startsWith(' the draft'));
        expect(g.attaches, 0);
      },
      variant: macOnly,
    );

    testWidgets(
      'an image right click at the Source mode caret opens the shared menu with Paste only and Paste attaches it once',
      (tester) async {
        final g = await wi147Pump(tester);
        await g.r.open();
        g.clipboard(png: fakePngBytes(12));
        await g.r.sourceCaret('Review the draft'.length);
        await g.rightClickAtCaret();

        _p330ExpectMenu(tester, [_p330InsertTable, _p330Paste]);
        await _p330Choose(tester, 'editor-menu-paste');
        await g.r.releaseAll();
        expect(g.r.attachments.addBytesCalls, hasLength(1));
      },
      variant: macOnly,
    );
  });

  // ----------------------------------- path 5: a row without a field

  group('path 5 the menu of a row without a field (AC1)', () {
    testWidgets(
      'a right click on a word of a row without a field opens the shared menu with Cut Copy and Paste and Paste pastes once',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: '$_p330IdleRow\n$_p330FieldRow',
        );
        await m.focus('beta field row');
        final (host, row) = m.rowOf('alpha plain words')!;
        expect(host.rowField(row), isNull, reason: 'fixture: no field');

        await m.rightClickWord('alpha plain words', 'plain');

        _p330ExpectMenu(tester, [
          _p330InsertTable,
          _p330Cut,
          _p330Copy,
          _p330Paste,
        ]);
        await _p330Choose(tester, 'editor-menu-paste');
        expect(m.body, contains('- alpha $wi438Clip words'));
        expect(wi438Clip.allMatches(m.body).length, 1, reason: 'once');
      },
      variant: macOnly,
    );
  });

  // ------------------------- AC6: grid right click reveals before menu

  group('grid right click keeps the caret move and reveal (AC6)', () {
    testWidgets(
      'a right click on a rendered cell moves the caret and reveals the table before the shared menu opens',
      (tester) async {
        final (b, _) = await _p330PumpTable(tester);
        final offset = _p330At('parser', plus: 2);
        final mouse = await tester.startGesture(
          _p330Glyph(b, offset),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await tester.pump();
        await tester.pump();

        // Pressed, not yet released: caret and reveal first, no menu.
        expectTableRevealed(0, 1, reason: 'revealed on the press');
        expect(b.selection(), TextSelection.collapsed(offset: offset));
        expect(b.view().focusedRow, 1, reason: 'the table row has focus');
        expect(_p330Menu, findsNothing, reason: 'no menu before the release');

        await mouse.up();
        await tester.pump();
        await mouse.removePointer();
        await tester.pumpAndSettle();

        expect(_p330Menu, findsOneWidget, reason: 'the shared menu opens');
        expectTableRevealed(0, 1, reason: 'still revealed');
        expect(b.selection(), TextSelection.collapsed(offset: offset));
      },
      variant: macOnly,
    );

    testWidgets(
      'after the grid menu closes a click on the revealed table row puts the caret where clicked',
      (tester) async {
        final (b, _) = await _p330PumpTable(tester);
        await _p330Click(
          tester,
          _p330Glyph(b, _p330At('parser', plus: 2)),
          buttons: kSecondaryButton,
        );
        expect(_p330Menu, findsOneWidget, reason: 'the shared menu opens');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape, platform: 'macos');
        await tester.pumpAndSettle();
        expect(_p330Menu, findsNothing, reason: 'Escape closed it');
        expectTableRevealed(0, 1);
        await tester.pump(
          kDoubleTapTimeout + const Duration(milliseconds: 200),
        );

        // The revealed row's own layout, read now.
        final target = _p330At('open', plus: 2);
        await _p330Click(tester, _p330Glyph(b, target));

        expect(b.selection(), TextSelection.collapsed(offset: target));
        expect(b.view().focusedRow, 1);
      },
      variant: macOnly,
    );
  });
}
