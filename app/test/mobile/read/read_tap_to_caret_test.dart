// WI #309 (Spec #299 Req 17, User Story 5, ruling D15): a tap on a word in
// the read view opens the editor with the caret on the tapped character,
// mapped back to its offset in the markdown, and the tapped line's top where
// it was on screen (within one body line height, as far as the editor's
// scroll range allows). Taps that already act keep their action (Spec #248
// Req 33a). The Edit button and Today keep the caret at the end.
//
// The real read view and the real editor run on WI #263's note actions rig
// (a FakeVaultServer that stores notes); the tap-precedence guards use the
// read view rig. Invented note text only.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart'
    show MarkdownCheckbox;
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart'
    show editorStandInKey, shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

// ---------------------------------------------------------------- fixtures

/// A paragraph with bold, italic, code, link and wikilink markup.
const _inlineId = '01M9W309NL1NE000000000B001';
const _inlineBody =
    'Feed the **young** starter with _warm_ water and `50 g` of '
    '[rye flour](https://example.com/rye) or [[Rye ratios|the ratio note]] '
    'before noon.\n';

/// A heading, a bullet, a nested bullet, a numbered item, a task and a
/// quote.
const _blocksId = '01M9W309BL0CKS00000000B002';
const _blocksBody =
    '## Rye feeding schedule\n'
    '- Keep the jar loosely covered\n'
    '  - Check the rise mark twice\n'
    '12. Stir in the second feed\n'
    '- [ ] Label the jar lid\n'
    '\n'
    '> Bubbles mean it is ready\n';

/// Paragraphs around a table, short enough to leave blank space below.
const _layoutId = '01M9W309LAY0VT00000000B003';
const _layoutBody =
    'Morning feed went well.\n'
    '\n'
    '| Flour | Water |\n'
    '|---|---|\n'
    '| rye | 80% |\n'
    '\n'
    'Evening feed is due.\n'
    '\n'
    'Starter smells sweet.\n';

/// 40 one-line paragraphs, then a Note footer (which the editor never
/// shows): taller in the editor than the read view can scroll past.
const _longId = '01M9W309L0NG0000000000B004';
String _entry(int n) => 'Entry ${n.toString().padLeft(2, '0')} rye.';
final String _longPerson =
    '${[for (var n = 1; n <= 40; n++) _entry(n)].join('\n\n')}\n';
const _longFooter =
    '<!-- memex:topics -->\n'
    '[[Baking~about]]\n'
    '#weekly\n';

/// Yesterday's daily note with a Topics footer.
const _dailyBody =
    'Moved the jar to the warm shelf\n'
    '<!-- memex:topics -->\n'
    '[[Baking~about]]\n';

/// Stores the WI's notes on the rig's server.
void _serveNotes(Wi263Server server) {
  final at = wi263Now.millisecondsSinceEpoch;
  void put(String id, String title, String body) => server.put(
    Wi263Note(id: id, title: title, body: body, role: 'topic', updatedAt: at),
  );
  put(_inlineId, 'Starter care', _inlineBody);
  put(_blocksId, 'Feeding plan', _blocksBody);
  put(_layoutId, 'Feed log', _layoutBody);
  put(_longId, 'Starter log', '$_longPerson$_longFooter');
  server.put(
    Wi263Note(
      id: wi263YesterdayNote,
      title: wi263Yesterday,
      body: _dailyBody,
      role: 'daily',
      version: 4,
      updatedAt: at - 86400000,
    ),
  );
}

Future<NoteActionsRig> _pump(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  double? textScale,
}) => pumpNoteActions(
  tester,
  size: size,
  textScale: textScale,
  setup: _serveNotes,
);

/// Opens note [id] from the Notes tab: its read view is shown.
Future<void> _openRead(
  WidgetTester tester,
  NoteActionsRig rig,
  String id,
) async {
  await rig.openFromNotes(tester, id);
  expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
  expect(rig.field, findsNothing, reason: 'the read view, not the editor');
}

// ------------------------------------------------------------ read view

/// The read view's vertical scrollable.
Finder get _readScrollable => find
    .descendant(
      of: find.byKey(wi263ReadViewKey),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

ScrollPosition _readPosition(WidgetTester tester) =>
    tester.state<ScrollableState>(_readScrollable).position;

/// The one RichText of the read view whose text holds [word].
Finder _readText(String word) => find.descendant(
  of: find.byKey(wi263ReadViewKey),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().contains(word),
  ),
);

RenderParagraph _paragraph(WidgetTester tester, String word) {
  final finder = _readText(word);
  expect(finder, findsOneWidget, reason: 'one read view text holds "$word"');
  return tester.renderObject<RenderParagraph>(finder);
}

/// The global rect of character [index] of [paragraph]'s text.
Rect _charRect(RenderParagraph paragraph, int index) {
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: index, extentOffset: index + 1),
  );
  expect(boxes, isNotEmpty, reason: 'character $index is laid out');
  final box = boxes.first.toRect();
  return paragraph.localToGlobal(box.topLeft) & box.size;
}

/// The global rect of character [at] of [word] in the read view.
Rect _wordCharRect(WidgetTester tester, String word, int at) {
  final paragraph = _paragraph(tester, word);
  final index = paragraph.text.toPlainText().indexOf(word) + at;
  return _charRect(paragraph, index);
}

/// Scrolls the read view so that global y [from] moves to [to] (clamped to
/// its scroll range).
Future<void> _scrollRead(WidgetTester tester, double from, double to) async {
  final p = _readPosition(tester);
  p.jumpTo((p.pixels + from - to).clamp(p.minScrollExtent, p.maxScrollExtent));
  await tester.pump();
}

/// Taps the left quarter of character [at] of [word] in the read view (so
/// the tap lands on that character's start), first scrolling it to global
/// y [screenY] when given, else into the middle of the screen when it is
/// near an edge. Returns the character's global rect when tapped.
Future<Rect> _tapWord(
  WidgetTester tester,
  String word, {
  int at = 0,
  double? screenY,
}) async {
  var rect = _wordCharRect(tester, word, at);
  final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final to =
      screenY ??
      (rect.top < 160 || rect.bottom > height - 160 ? height / 2 : null);
  if (to != null) {
    await _scrollRead(tester, rect.top, to);
    rect = _wordCharRect(tester, word, at);
  }
  await tester.tapAt(Offset(rect.left + rect.width / 4, rect.center.dy));
  await settleMobile(tester);
  return rect;
}

// --------------------------------------------------------------- editor

EditableTextState _editorState(WidgetTester tester, NoteActionsRig rig) {
  expect(rig.field, findsOneWidget, reason: 'the editor is shown');
  return tester.state<EditableTextState>(
    find.descendant(
      of: rig.field,
      matching: find.byType(EditableText),
      matchRoot: true,
    ),
  );
}

/// Expects the editor shown with a collapsed caret at [offset].
void _expectCaret(WidgetTester tester, NoteActionsRig rig, int offset) {
  expect(rig.field, findsOneWidget, reason: 'the tap entered the editor');
  final selection = rig.editable(tester).controller.selection;
  expect(selection.isCollapsed, isTrue, reason: 'a caret, not a range');
  expect(selection.baseOffset, offset, reason: 'the caret offset');
}

/// The global rect of the character at [offset] in the editor field.
Rect _editorCharRect(WidgetTester tester, NoteActionsRig rig, int offset) {
  final editable = _editorState(tester, rig).renderEditable;
  final boxes = editable.getBoxesForSelection(
    TextSelection(baseOffset: offset, extentOffset: offset + 1),
  );
  expect(boxes, isNotEmpty, reason: 'character $offset is laid out');
  final box = boxes.first.toRect();
  return editable.localToGlobal(box.topLeft) & box.size;
}

/// The editor field's body line height.
double _editorLineHeight(WidgetTester tester, NoteActionsRig rig) =>
    _editorState(tester, rig).renderEditable.preferredLineHeight;

/// The editor field's scroll position.
ScrollPosition _editorScroll(WidgetTester tester, NoteActionsRig rig) => tester
    .state<ScrollableState>(
      find.descendant(of: rig.field, matching: find.byType(Scrollable)),
    )
    .position;

/// The note screen controller of the shown read view.
MobileNoteController _controller(WidgetTester tester) {
  final controller = MobileNoteController.maybeOf(
    tester.element(shown(find.byKey(wi263ReadViewKey))),
  );
  expect(controller, isNotNull, reason: 'the read view has a controller');
  return controller!;
}

void main() {
  holdFontFetches();

  group('AC1 a tap on a paragraph word', () {
    testWidgets(
      'a tap on a word after bold and italic markup opens the editor with the caret on that character',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);

        await _tapWord(tester, 'water', at: 2);

        _expectCaret(tester, rig, _inlineBody.indexOf('water') + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a word after code link and wikilink markup opens the editor with the caret on that character',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);

        await _tapWord(tester, 'noon', at: 1);

        _expectCaret(tester, rig, _inlineBody.indexOf('noon') + 1);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap inside a bold run puts the caret on the tapped character',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);

        await _tapWord(tester, 'young', at: 2);

        _expectCaret(tester, rig, _inlineBody.indexOf('young') + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap inside a code span puts the caret on the tapped character',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);

        await _tapWord(tester, '50 g', at: 1);

        _expectCaret(tester, rig, _inlineBody.indexOf('50 g') + 1);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a word of a daily note maps into its person section above the footer',
      (tester) async {
        final rig = await _pump(tester);
        await rig.tapTab(tester, MobileTab.days);
        await tapShown(tester, find.byKey(wi263DaysRowKey(wi263Yesterday)));
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);

        await _tapWord(tester, 'shelf', at: 3);

        _expectCaret(tester, rig, _dailyBody.indexOf('shelf') + 3);
        expect(
          rig.editable(tester).controller.text,
          isNot(contains('memex:topics')),
          reason: 'the editor shows the person section only',
        );
      },
      variant: _ios,
    );
  });

  group('AC2 a tap on a block with a marker', () {
    testWidgets(
      'a tap in a heading opens the editor with the caret past its hashes',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'schedule', at: 3);

        _expectCaret(tester, rig, _blocksBody.indexOf('schedule') + 3);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap in a bullet item opens the editor with the caret past its marker',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'loosely', at: 2);

        _expectCaret(tester, rig, _blocksBody.indexOf('loosely') + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap in a nested bullet item opens the editor with the caret past its indentation and marker',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'rise', at: 1);

        _expectCaret(tester, rig, _blocksBody.indexOf('rise') + 1);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap in a numbered item opens the editor with the caret past its number',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'second', at: 2);

        _expectCaret(tester, rig, _blocksBody.indexOf('second') + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a task text opens the editor with the caret past its marker and box',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'lid', at: 1);

        _expectCaret(tester, rig, _blocksBody.indexOf('lid') + 1);
        expect(
          rig.editable(tester).controller.text,
          contains('- [ ] Label the jar lid'),
          reason: 'the tap on the text did not toggle the task',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap in a quote opens the editor with the caret past its marker',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'ready', at: 2);

        _expectCaret(tester, rig, _blocksBody.indexOf('ready') + 2);
      },
      variant: _ios,
    );
  });

  group('AC3 the tapped line keeps its place on screen', () {
    testWidgets(
      'a tapped line mid note keeps its top on screen when the editor opens',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(20)) + 9;

        final read = await _tapWord(tester, _entry(20), at: 9, screenY: 420);

        _expectCaret(tester, rig, offset);
        expect(read.top, closeTo(420, 1), reason: 'tapped at y 420');
        expect(
          _editorCharRect(tester, rig, offset).top,
          closeTo(read.top, _editorLineHeight(tester, rig)),
          reason: 'the line top within one body line height',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tapped line low on screen keeps its top on screen when the editor opens',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(12)) + 6;

        final read = await _tapWord(tester, _entry(12), at: 6, screenY: 640);

        _expectCaret(tester, rig, offset);
        expect(
          _editorCharRect(tester, rig, offset).top,
          closeTo(read.top, _editorLineHeight(tester, rig)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap at the end of a long note opens the editor clamped to the end of its scroll range',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final read = _readPosition(tester);
        read.jumpTo(read.maxScrollExtent);
        await tester.pump();
        final offset = _longPerson.indexOf(_entry(40)) + 9;

        final tapped = await _tapWord(tester, _entry(40), at: 9);

        _expectCaret(tester, rig, offset);
        final scroll = _editorScroll(tester, rig);
        expect(scroll.maxScrollExtent, greaterThan(0));
        expect(
          scroll.pixels,
          closeTo(scroll.maxScrollExtent, 0.5),
          reason: 'as far as the range allows',
        );
        expect(
          _editorCharRect(tester, rig, offset).top,
          greaterThan(tapped.top),
          reason: 'the line could not rise to its read view height',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on the first line of a note opens the editor clamped to the top of its scroll range',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(1)) + 6;

        await _tapWord(tester, _entry(1), at: 6);

        _expectCaret(tester, rig, offset);
        expect(_editorScroll(tester, rig).pixels, closeTo(0, 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'edit with a caret and a line top opens the editor with that line at that top',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(25)) + 3;

        _controller(tester).edit(caret: offset, lineTop: 300);
        await settleMobile(tester);

        _expectCaret(tester, rig, offset);
        expect(
          _editorCharRect(tester, rig, offset).top,
          closeTo(300, _editorLineHeight(tester, rig)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'edit with a line top below the reachable range opens the editor at the top of its range',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(2)) + 3;

        _controller(tester).edit(caret: offset, lineTop: 5000);
        await settleMobile(tester);

        _expectCaret(tester, rig, offset);
        expect(_editorScroll(tester, rig).pixels, closeTo(0, 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'edit with a line top above the screen opens the editor at the end of its range',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(38)) + 3;

        _controller(tester).edit(caret: offset, lineTop: -5000);
        await settleMobile(tester);

        _expectCaret(tester, rig, offset);
        final scroll = _editorScroll(tester, rig);
        expect(scroll.pixels, closeTo(scroll.maxScrollExtent, 0.5));
      },
      variant: _ios,
    );
  });

  group('AC4 taps with no text position', () {
    testWidgets(
      'a tap on a table puts the caret at the end of the table last line',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _layoutId);
        final cell = _readText('rye');
        expect(cell, findsOneWidget);

        await tester.tapAt(tester.getCenter(cell));
        await settleMobile(tester);

        _expectCaret(
          tester,
          rig,
          _layoutBody.indexOf('| rye | 80% |') + '| rye | 80% |'.length,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on blank space between blocks puts the caret at the end of the block above',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _layoutId);
        final above = tester.getRect(_readText('Evening feed is due.'));
        final below = tester.getRect(_readText('Starter smells sweet.'));
        expect(below.top - above.bottom, greaterThan(4), reason: 'a gap');

        await tester.tapAt(Offset(60, (above.bottom + below.top) / 2));
        await settleMobile(tester);

        _expectCaret(
          tester,
          rig,
          _layoutBody.indexOf('Evening feed is due.') +
              'Evening feed is due.'.length,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap below the last block puts the caret at the end of the text',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _layoutId);
        final last = tester.getRect(_readText('Starter smells sweet.'));
        final below = Offset(last.center.dx, last.bottom + 16);
        expect(
          tester.getRect(find.byKey(wi263ReadViewKey)).contains(below),
          isTrue,
          reason: 'below the last block, inside the read view',
        );

        await tester.tapAt(below);
        await settleMobile(tester);

        _expectCaret(tester, rig, _layoutBody.length);
      },
      variant: _ios,
    );

    // Lead ruling R6 (Spec #299 ledger L9): the excerpt card day header
    // keeps opening its day (AC5); a tap on the excerpt text enters Edit
    // with the caret at the end of the transclusion line.
    testWidgets(
      'a tap on an excerpt card text puts the caret at the end of the transclusion line',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining(readExcerptText, findRichText: true),
        );
        final controller = MobileNoteController.maybeOf(
          tester.element(shown(find.byKey(readViewKey))),
        )!;

        await tapText(tester, readExcerptText);

        expect(find.byKey(editorStandInKey(readNoteId)), findsOneWidget);
        const line = '![[2026-11-28#^b1]]';
        expect(
          controller.takeCaret()?.caret,
          readNoteBody.indexOf(line) + line.length,
        );
        expect(rig.state.top?.noteId, readNoteId, reason: 'no day opened');
      },
      variant: _ios,
    );
  });

  group('AC5 taps that act keep their action', () {
    testWidgets(
      'a tap on an external link opens it and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        await tapText(tester, 'the rye guide');

        expect(rig.opener.opened, ['https://example.com/rye']);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a wikilink opens its note and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        await tapText(tester, 'Rye ratios');

        expect(rig.state.top?.noteId, ryeNoteId);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(find.byKey(editorStandInKey(ryeNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a task checkbox toggles it and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final box = shown(
          find.descendant(
            of: find.byKey(readTaskKey(5)),
            matching: find.byType(MarkdownCheckbox),
          ),
        );
        expect(box, findsOneWidget);

        await tester.tap(box);
        await settleMobile(tester);

        expect(rig.contentMd, contains('- [x] Order more rye flour'));
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('a tap on an inline image does not enter the editor', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, photoNoteId);
      final image = shown(find.byKey(readImageKey(readImageName)));
      expect(image, findsOneWidget);

      await tester.tap(image);
      await settleMobile(tester);

      expect(find.byKey(editorStandInKey(photoNoteId)), findsNothing);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'a tap on an excerpt card day opens that day and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(tester, find.text('2026-11-28', findRichText: true));

        await tapText(tester, '2026-11-28');

        expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
          readNoteId,
          day28NoteId,
        ]);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a footer topic opens it and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('Baking', findRichText: true),
        );

        await tapText(tester, 'Baking');

        expect(rig.state.visibleNoteId, bakingNoteId);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a footer tag opens it and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('#fermentation', findRichText: true),
        );

        await tapText(tester, '#fermentation');

        expect(rig.state.tab, MobileTab.tags);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a backlink opens its note and does not enter the editor',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('Bread baking', findRichText: true),
        );

        await tapText(tester, 'Bread baking');

        expect(rig.state.visibleNoteId, breadNoteId);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC6 the Edit button and Today keep the caret at the end', () {
    testWidgets(
      'after a tap to caret entry and Done the Edit button opens the editor with the caret at the end',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);
        await _tapWord(tester, 'noon', at: 1);
        _expectCaret(tester, rig, _inlineBody.indexOf('noon') + 1);

        await tapShown(tester, find.byKey(wi263DoneKey));
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
        await rig.tapEdit(tester);

        _expectCaret(tester, rig, _inlineBody.length);
      },
      variant: _ios,
    );

    testWidgets(
      'Today opens with the caret at the end after a tap to caret entry in a note',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);
        await _tapWord(tester, 'young', at: 1);
        _expectCaret(tester, rig, _inlineBody.indexOf('young') + 1);

        // The focused field at inset 0 shows the keyboard row, which hides
        // the tab bar (#308, D9): the keyboard goes down first.
        await unfocusTextField(tester);
        await rig.tapTab(tester, MobileTab.today);

        expect(rig.state.tab, MobileTab.today);
        expect(rig.editable(tester).controller.text, wi263TodayBody);
        _expectCaret(tester, rig, wi263TodayBody.length);
      },
      variant: _ios,
    );

    testWidgets(
      'the read body semantics tap opens the editor with the caret at the end',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _pump(tester);
        await _openRead(tester, rig, _inlineId);

        tester.semantics.performAction(
          find.semantics.byPredicate(
            (n) => n.getSemanticsData().hint == 'Edit',
          ),
          SemanticsAction.tap,
        );
        await settleMobile(tester);

        _expectCaret(tester, rig, _inlineBody.length);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'edit with a caret past the end of the person text puts it at the end',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);

        _controller(tester).edit(caret: _longPerson.length + 40, lineTop: 300);
        await settleMobile(tester);

        _expectCaret(tester, rig, _longPerson.length);
      },
      variant: _ios,
    );
  });

  group('AC8 iPad right column and 200 percent text', () {
    testWidgets(
      'a tap on a word in the iPad right column opens the editor with the caret on that character',
      (tester) async {
        final rig = await _pump(tester, size: MobileSize.iPad);
        await _openRead(tester, rig, _inlineId);

        await _tapWord(tester, 'noon', at: 2);

        _expectCaret(tester, rig, _inlineBody.indexOf('noon') + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'on the iPad a tapped line keeps its top on screen when the editor opens',
      (tester) async {
        final rig = await _pump(tester, size: MobileSize.iPad);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(18)) + 9;

        final read = await _tapWord(tester, _entry(18), at: 9, screenY: 400);

        _expectCaret(tester, rig, offset);
        expect(
          _editorCharRect(tester, rig, offset).top,
          closeTo(read.top, _editorLineHeight(tester, rig)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a word at 200 percent text opens the editor with the caret on that character',
      (tester) async {
        final rig = await _pump(tester, textScale: 2.0);
        await _openRead(tester, rig, _blocksId);
        expect(find.text('Edit'), findsNothing, reason: 'Edit is hidden');

        await _tapWord(tester, 'loosely', at: 4);

        _expectCaret(tester, rig, _blocksBody.indexOf('loosely') + 4);
      },
      variant: _ios,
    );

    testWidgets(
      'at 200 percent text a tapped line keeps its top on screen when the editor opens',
      (tester) async {
        final rig = await _pump(tester, textScale: 2.0);
        await _openRead(tester, rig, _longId);
        final offset = _longPerson.indexOf(_entry(15)) + 9;

        final read = await _tapWord(tester, _entry(15), at: 9, screenY: 380);

        _expectCaret(tester, rig, offset);
        expect(
          _editorCharRect(tester, rig, offset).top,
          closeTo(read.top, _editorLineHeight(tester, rig)),
        );
      },
      variant: _ios,
    );
  });

  group('the line top stays above a rising keyboard', () {
    /// Taps entry 12 of the long note at global y 640 and raises the
    /// keyboard [frames] frames after the tap (the editor's own focus
    /// raises it on a device while the line top is still being kept).
    Future<NoteActionsRig> tapThenRaiseKeyboard(
      WidgetTester tester,
      int frames,
    ) async {
      final rig = await _pump(tester);
      await _openRead(tester, rig, _longId);
      final offset = _longPerson.indexOf(_entry(12)) + 6;
      var rect = _wordCharRect(tester, _entry(12), 6);
      await _scrollRead(tester, rect.top, 640);
      rect = _wordCharRect(tester, _entry(12), 6);

      await tester.tapAt(Offset(rect.left + rect.width / 4, rect.center.dy));
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 291);
      addTearDown(() => tester.view.viewInsets = FakeViewPadding.zero);
      await settleMobile(tester);

      _expectCaret(tester, rig, offset);
      return rig;
    }

    /// The caret's global rect is inside the editor field's visible rect.
    void expectCaretInsideField(WidgetTester tester, NoteActionsRig rig) {
      final editable = _editorState(tester, rig).renderEditable;
      final selection = rig.editable(tester).controller.selection;
      final local = editable.getLocalRectForCaret(
        TextPosition(offset: selection.baseOffset),
      );
      final caret = editable.localToGlobal(local.topLeft) & local.size;
      final field = editable.localToGlobal(Offset.zero) & editable.size;
      expect(
        field.bottom,
        lessThan(844 - 200),
        reason: 'the keyboard shrank the field',
      );
      expect(caret.top, greaterThanOrEqualTo(field.top - 0.5));
      expect(
        caret.bottom,
        lessThanOrEqualTo(field.bottom + 0.5),
        reason: 'the caret line is above the keyboard',
      );
    }

    testWidgets(
      'a tapped line low on screen stays above the keyboard raised right after the tap',
      (tester) async {
        final rig = await tapThenRaiseKeyboard(tester, 1);

        expectCaretInsideField(tester, rig);
      },
      variant: _ios,
    );

    testWidgets(
      'a tapped line low on screen stays above the keyboard raised several frames after the tap',
      (tester) async {
        final rig = await tapThenRaiseKeyboard(tester, 8);

        expectCaretInsideField(tester, rig);
      },
      variant: _ios,
    );
  });

  group('a tap on blank space below the last block', () {
    testWidgets(
      'a tap far below a short note puts the caret at the end of the text',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _layoutId);
        final last = tester.getRect(_readText('Starter smells sweet.'));
        final view = tester.getRect(find.byKey(wi263ReadViewKey));
        final below = Offset(
          last.center.dx,
          (last.bottom + view.bottom) / 2 + 40,
        );
        expect(below.dy - last.bottom, greaterThan(150), reason: 'far below');
        expect(below.dy, lessThan(view.bottom), reason: 'inside the read view');

        await tester.tapAt(below);
        await settleMobile(tester);

        _expectCaret(tester, rig, _layoutBody.length);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap just under the last block of a daily note with a footer puts the caret at the end of its text',
      (tester) async {
        final rig = await _pump(tester);
        await rig.tapTab(tester, MobileTab.days);
        await tapShown(tester, find.byKey(wi263DaysRowKey(wi263Yesterday)));
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
        final last = tester.getRect(_readText('warm shelf'));

        await tester.tapAt(Offset(last.center.dx, last.bottom + 10));
        await settleMobile(tester);

        final text = rig.editable(tester).controller.text;
        expect(text, startsWith('Moved the jar to the warm shelf'));
        _expectCaret(tester, rig, text.length);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap just under the last block of a note with a footer puts the caret at the end of its text',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _longId);
        final read = _readPosition(tester);
        read.jumpTo(read.maxScrollExtent);
        await tester.pump();
        final last = tester.getRect(_readText(_entry(40)));

        await tester.tapAt(Offset(last.center.dx, last.bottom + 10));
        await settleMobile(tester);

        _expectCaret(tester, rig, _longPerson.length);
      },
      variant: _ios,
    );
  });

  group('a task checkbox tap target stays clear of the task text', () {
    // Lead ruling R5: a 44 x 44 box centred on the circle toggles; the text
    // outside it enters Edit.
    Finder target() => shown(find.byKey(const Key('mobile-task-4')));

    testWidgets(
      'a tap on the first character of a task text opens the editor and keeps the box unchecked',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);

        await _tapWord(tester, 'Label', at: 0);

        _expectCaret(tester, rig, _blocksBody.indexOf('Label'));
        expect(
          rig.editable(tester).controller.text,
          contains('- [ ] Label the jar lid'),
          reason: 'the tap on the text did not toggle the task',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the task tap target is 44 wide and centred on its checkbox circle',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);
        expect(rig.field, findsNothing);

        final box = tester.getRect(target());
        final circle = tester.getRect(
          find.descendant(
            of: target(),
            matching: find.byType(MarkdownCheckbox),
          ),
        );
        final text = _wordCharRect(tester, 'Label', 0);
        expect(box.width, closeTo(44, 0.01));
        expect(box.height, greaterThanOrEqualTo(44 - 0.01));
        expect(box.center.dx, closeTo(circle.center.dx, 0.01));
        expect(box.center.dy, closeTo(circle.center.dy, 0.01));
        expect(box.right, lessThanOrEqualTo(text.left + 0.01));
      },
      variant: _ios,
    );

    testWidgets(
      'a tap just inside the right edge of the task tap target toggles the task',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);
        final box = tester.getRect(target());

        await tester.tapAt(Offset(box.right - 2, box.center.dy));
        await settleMobile(tester);

        expect(rig.field, findsNothing, reason: 'still the read view');
        expect(rig.editorState.contentMd, contains('- [x] Label the jar lid'));
      },
      variant: _ios,
    );

    testWidgets(
      'a tap just inside the left edge of the task tap target toggles the task',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);
        final box = tester.getRect(target());

        await tester.tapAt(Offset(box.left + 2, box.center.dy));
        await settleMobile(tester);

        expect(rig.field, findsNothing, reason: 'still the read view');
        expect(rig.editorState.contentMd, contains('- [x] Label the jar lid'));
      },
      variant: _ios,
    );

    testWidgets(
      'a tap just outside the left edge of the task tap target opens the editor and keeps the box unchecked',
      (tester) async {
        final rig = await _pump(tester);
        await _openRead(tester, rig, _blocksId);
        final box = tester.getRect(target());

        await tester.tapAt(Offset(box.left - 2, box.center.dy));
        await settleMobile(tester);

        expect(rig.field, findsOneWidget, reason: 'the tap entered the editor');
        expect(
          rig.editable(tester).controller.text,
          contains('- [ ] Label the jar lid'),
        );
      },
      variant: _ios,
    );
  });
}
