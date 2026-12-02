// WI #309 verify pins (Spec #299 Req 17, ruling D15): contracts the red-mode
// tests leave open. The controller hands the caret over once and Done drops
// a caret nobody took; a tap that maps to no text position hands the editor
// the line top of the block's last line; a tap above the first block (the
// title) keeps the caret at the end.
//
// The read view rig's editor stand-in never takes the caret, so these tests
// read it with takeCaret. Invented note text only.
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart' show editorStandInKey, shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

MobileNoteController _controller(WidgetTester tester) {
  final controller = MobileNoteController.maybeOf(
    tester.element(shown(find.byKey(readViewKey))),
  );
  expect(controller, isNotNull, reason: 'the read view has a controller');
  return controller!;
}

/// The global rect of the shown RichText holding [text].
Rect _rectOf(WidgetTester tester, String text) =>
    tester.getRect(shownRichTextContaining(text).first);

void main() {
  holdFontFetches();

  group('MobileNoteController hands the caret over once', () {
    test('edit with a caret and a line top gives both to takeCaret once', () {
      final controller = MobileNoteController();

      controller.edit(caret: 7, lineTop: 120.5);

      expect(controller.editing, isTrue);
      final taken = controller.takeCaret();
      expect(taken?.caret, 7);
      expect(taken?.lineTop, 120.5);
      expect(controller.takeCaret(), isNull, reason: 'taken once');
    });

    test('edit with a caret and no line top gives a null line top', () {
      final controller = MobileNoteController();

      controller.edit(caret: 3);

      final taken = controller.takeCaret();
      expect(taken?.caret, 3);
      expect(taken?.lineTop, isNull);
    });

    test('edit with no caret leaves nothing to take', () {
      final controller = MobileNoteController();

      controller.edit();

      expect(controller.editing, isTrue);
      expect(controller.takeCaret(), isNull);
    });

    test('done clears a caret the editor never took', () {
      final controller = MobileNoteController();
      controller.edit(caret: 9, lineTop: 200);

      controller.done();

      expect(controller.editing, isFalse);
      expect(controller.takeCaret(), isNull);
    });

    test('a second edit while editing keeps the first caret', () {
      final controller = MobileNoteController();
      controller.edit(caret: 4, lineTop: 80);

      controller.edit(caret: 11, lineTop: 300);

      final taken = controller.takeCaret();
      expect(taken?.caret, 4);
      expect(taken?.lineTop, 80);
    });
  });

  group('read view taps with no text position', () {
    testWidgets(
      'a tap on a table hands the editor the line top of the table last row',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(tester, find.text('100% rye', findRichText: true));
        final controller = _controller(tester);
        final last = _rectOf(tester, '100% rye');

        await tester.tapAt(last.center);
        await settleMobile(tester);

        expect(find.byKey(editorStandInKey(readNoteId)), findsOneWidget);
        final taken = controller.takeCaret();
        final line = readNoteBody.indexOf('| 100% rye | 85% | brick |');
        expect(taken?.caret, line + '| 100% rye | 85% | brick |'.length);
        // The last row's top, not the table's top: within one row.
        expect(taken?.lineTop, isNotNull);
        expect(taken!.lineTop!, closeTo(last.top, last.height));
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on blank space below a quote hands the editor the line top of its last line',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('Smell is the best', findRichText: true),
        );
        final controller = _controller(tester);
        final quote = _rectOf(tester, 'Smell is the best timer.');
        final para = _rectOf(tester, '100 g');
        expect(para.top - quote.bottom, greaterThan(4), reason: 'a gap');

        await tester.tapAt(Offset(60, (quote.bottom + para.top) / 2));
        await settleMobile(tester);

        final taken = controller.takeCaret();
        const line = '> Smell is the best timer.';
        expect(taken?.caret, readNoteBody.indexOf(line) + line.length);
        expect(taken?.lineTop, isNotNull);
        expect(taken!.lineTop!, closeTo(quote.top, quote.height));
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on the title above the first block enters the editor with the caret at the end',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final controller = _controller(tester);
        final title = _rectOf(tester, readNoteTitle);
        final heading = _rectOf(tester, 'Feeding');
        expect(title.bottom, lessThanOrEqualTo(heading.top));

        await tester.tapAt(title.center);
        await settleMobile(tester);

        expect(find.byKey(editorStandInKey(readNoteId)), findsOneWidget);
        expect(controller.takeCaret(), isNull, reason: 'the caret at the end');
      },
      variant: _ios,
    );
  });
}
