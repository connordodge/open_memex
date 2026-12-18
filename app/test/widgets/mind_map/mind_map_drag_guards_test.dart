// WI #375 (C5, Spec #349 R65, R70; rulings D2, D14): what must NOT start a
// drag on the desktop Map view. The layer's guards are each pinned here at
// the site that holds them, so a mutant that drops one fails a test:
// the central node (its text is the note's title), the node being edited
// (its box is a text field), a vault that can't be written (R65 is a write),
// a non-primary mouse button (the context menu's press) and a second pointer
// before the pickup (a pinch). The control in each test is the same press
// and move where nothing guards, which starts the drag (a drag of another
// card while one is edited; the same card with the primary button; the same
// press without the second pointer; a vault that can be written), so a pump
// that stopped mounting the layer fails them too (review r1 F6).
//
// Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_drag_rig.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

void main() {
  holdFontFetches();

  group('AC3 what starts no drag', () {
    testWidgets(
      'desktop a press on the central node and a move starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        final control = await h.pickUp('2.1');
        expect(h.ghost, findsOneWidget, reason: 'control: a branch drags');
        await control.up();
        await h.settle();

        final p = await h.pressAt(h.rectOf('c').center);
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isFalse, reason: 'the central node never drags');
        await p.up();
        await h.settle();
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty, reason: '0 PATCH');

        // A click on it still selects it: the layer takes no part in it.
        final click = await h.pressAt(h.rectOf('c').center);
        await click.up();
        await h.settle();
        expect(h.ms.selection, isEmpty, reason: 'the central node selected');
      },
    );

    testWidgets(
      'desktop a press on the node being edited and a move starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester);
        h.map.select([2, 1]);
        h.map.startEdit();
        await h.settle();
        expect(h.ms.editing, isNotNull, reason: 'precondition: editing 2.1');

        // Control: another card drags while 2.1 is edited.
        final control = await h.pickUp('2.0');
        expect(h.ghost, findsOneWidget, reason: 'control: 2.0 drags');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await control.up();
        await h.settle();
        // Pressing another card ends the edit: edit 2.1 again.
        h.map.select([2, 1]);
        h.map.startEdit();
        await h.settle();
        expect(h.ms.editing, isNotNull, reason: 'editing 2.1 again');

        final p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isFalse, reason: 'the edited node is a text field');
        await p.up();
        await h.settle();
        expect(h.ms.editing, isNotNull, reason: 'the edit stays open');
      },
    );

    testWidgets(
      'desktop the same press and move in a vault that can be written starts a drag',
      (tester) async {
        // The control of the read-only test below.
        final h = await pumpMindMap(tester);
        final p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isTrue, reason: 'a writable map drags');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await p.up();
        await h.settle();
      },
    );

    testWidgets(
      'desktop a press and a move in a vault that cannot be written starts no drag',
      (tester) async {
        final h = await pumpMindMap(tester, canWrite: false);
        final p = await h.pressAt(h.rectOf('2.1').center);
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isFalse, reason: 'a read-only map never drags');
        await p.moveTo(h.rectOf('1').center);
        expect(h.dragShown, isFalse);
        await p.up();
        await h.settle();
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets('desktop a secondary button press and a move starts no drag', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      // Control: the primary button on the same card drags.
      final control = await h.pickUp('2.1');
      expect(h.ghost, findsOneWidget, reason: 'control: primary drags');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await control.up();
      await h.settle();

      final g = await tester.startGesture(
        h.rectOf('2.1').center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await g.moveBy(const Offset(5, 0));
      await tester.pump();
      await g.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(h.dragShown, isFalse, reason: 'only the primary button drags');
      await g.up();
      await h.settle();
      expect(h.ms.canUndo, isFalse);
    });

    testWidgets(
      'desktop a second pointer before the pickup abandons the press',
      (tester) async {
        final h = await pumpMindMap(tester);
        // Control: the same press and move without the second pointer.
        final control = await h.pickUp('2.1');
        expect(h.ghost, findsOneWidget, reason: 'control: one pointer drags');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await control.up();
        await h.settle();

        final p = await h.pressAt(h.rectOf('2.1').center);
        final second = await tester.startGesture(h.emptyPoint(), pointer: 9007);
        await tester.pump();
        await p.moveBy(const Offset(5, 0));
        await p.moveBy(const Offset(5, 0));
        expect(h.dragShown, isFalse, reason: 'two pointers are a pinch');
        await second.up();
        await p.up();
        await h.settle();
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty);
      },
    );
  });
}
