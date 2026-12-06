// WI #362 (A8, Spec #349 R47, R89, D14; board D3-11, pack 362): the task
// box A3 paints in a task card gets a press target
// (`mind-map-task-box-<key>`, 28 x 32 at the card's left edge). One click
// runs A2's `ToggleDone` (`[ ]` <-> `[x]`): one undo step (`Complete “X”` /
// `Reopen “X”`) and one save. The box takes the press: no select, no drag.
// Its semantics expose the checked state, so done is never shown by colour
// alone. Board D1's map: Flights booked 0.0 is done, Book by Friday 1.1 is
// open. Seams: `wi362_links_rig.dart`.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/wi362_links_rig.dart';

const _z = LogicalKeyboardKey.keyZ;

final _d1Body = lisbonBody(ginjinha: false);

const _open = '  - [ ] Book by Friday\n';
const _done = '  - [x] Book by Friday\n';

Future<void> _centre(MindMapHarness h, String key) async {
  await h.actualSize();
  await h.panSoThat(h.rectOf(key).center, h.canvasRect.center);
}

void main() {
  holdFontFetches();

  group('AC19 clicking the task box (R47, D14)', () {
    testWidgets(
      'clicking an open task box writes x once keeps the selection and a second click writes it open',
      (tester) async {
        final h = await wi362Pump(tester);
        final saved = h.updates.length;
        expect(h.body, contains(_open));
        await h.select('0.1');

        await tester.tap(h.taskBox('1.1'), kind: PointerDeviceKind.mouse);
        expect(h.selectedKey, '0.1', reason: 'the box took the press');
        await h.settle();

        expect(h.nodeAt('1.1')?.task, MindMapTask.done);
        expect(h.body, _d1Body.replaceFirst(_open, _done));
        expect(h.ms.undoLabel, 'Complete “Book by Friday”');
        expect(h.ms.editing, isNull);
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
        expect(h.notes.updateBodies.last, contains(_done));

        await h.click(h.taskBox('1.1'));
        expect(h.selectedKey, '0.1');
        expect(h.nodeAt('1.1')?.task, MindMapTask.open);
        expect(h.body, _d1Body);
        expect(h.ms.undoLabel, 'Reopen “Book by Friday”');
        await h.fireDebounce();
        expect(h.updates.length - saved, 2);

        // Command Z steps back through both clicks.
        await h.press(_z, wi360Meta);
        expect(h.body, _d1Body.replaceFirst(_open, _done));
        await h.press(_z, wi360Meta);
        expect(h.body, _d1Body);
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets('clicking a done task box writes it open and selects nothing', (
      tester,
    ) async {
      final h = await wi362Pump(tester);
      expect(h.selectedKey, isNull);
      expect(h.body, contains('  - [x] Flights booked\n'));

      await h.click(h.taskBox('0.0'));

      expect(h.selectedKey, isNull, reason: 'no select');
      expect(h.nodeAt('0.0')?.task, MindMapTask.open);
      expect(h.body, contains('  - [ ] Flights booked\n'));
      expect(h.ms.undoLabel, 'Reopen “Flights booked”');
    });

    testWidgets(
      'dragging from the task box toggles nothing and moves nothing',
      (tester) async {
        final h = await wi362Pump(tester);
        await h.select('0.1');
        final from = tester.getCenter(h.taskBox('1.1'));

        final drag = await tester.startGesture(
          from,
          kind: PointerDeviceKind.mouse,
        );
        for (var i = 1; i <= 6; i++) {
          await drag.moveTo(from + Offset(10.0 * i, 8.0 * i));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await drag.up();
        await h.settle();

        expect(h.body, _d1Body, reason: 'a drag is not a click');
        expect(h.selectedKey, '0.1');
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'the task box press target is 28 by 32 at the card left edge and a press beside it selects',
      (tester) async {
        final h = await wi362Pump(tester);
        await _centre(h, '1.1');
        final card = h.rectOf('1.1');
        final box = tester.getRect(h.taskBox('1.1'));

        expect(box.left, closeTo(card.left, 1));
        expect(box.width, closeTo(28, 1));
        expect(box.height, closeTo(32, 1));
        expect(box.center.dy, closeTo(card.center.dy, 1));

        // At 200% it scales with the card.
        h.viewportApi.set(MindMapViewport(offset: h.viewport!.offset, zoom: 2));
        await h.settle();
        final card2 = h.rectOf('1.1');
        final box2 = tester.getRect(h.taskBox('1.1'));
        expect(box2.left, closeTo(card2.left, 1.5));
        expect(box2.width, closeTo(56, 1.5));
        expect(box2.height, closeTo(64, 1.5));

        // Just right of the box is the card body: it selects.
        await tester.tapAt(
          Offset(box2.right + 6, card2.center.dy),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        expect(h.selectedKey, '1.1');
        expect(h.body, _d1Body, reason: 'no toggle');
      },
    );

    testWidgets(
      'a click on the card body then one on its task box edits nothing and the reverse order edits nothing',
      (tester) async {
        final h = await wi362Pump(tester);
        await _centre(h, '1.1');
        final card = h.rectOf('1.1');
        final box = tester.getRect(h.taskBox('1.1'));
        final beside = Offset(box.right + 6, card.center.dy);

        // Body first: a second press on the same card is the box's, so it is
        // no double-click.
        await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(h.taskBox('1.1'), kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.ms.editing, isNull, reason: 'body then box');
        expect(h.nodeAt('1.1')?.task, MindMapTask.done);
        expect(h.editField, findsNothing);

        // Box first: it arms no double-click for the body click after it.
        await h.wait(const Duration(seconds: 1));
        await tester.tap(h.taskBox('1.1'), kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.ms.editing, isNull, reason: 'box then body');
        expect(h.nodeAt('1.1')?.task, MindMapTask.open);
        expect(h.editField, findsNothing);
        expect(h.selectedKey, '1.1');
      },
    );

    testWidgets('a card without a task has no task box', (tester) async {
      final h = await wi362Pump(tester);
      expect(h.taskBox('1.1'), findsOneWidget);
      expect(h.taskBox('0.0'), findsOneWidget);
      for (final key in ['0.1', '1.0', '3.0', 'c', '0']) {
        expect(h.taskBox(key), findsNothing, reason: key);
      }
    });
  });

  group('AC20 task box semantics (R89)', () {
    testWidgets(
      'the task box semantics report checked for x and unchecked for an open box',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await wi362Pump(tester);

        expect(
          tester.getSemantics(h.taskBox('0.0')),
          isSemantics(hasCheckedState: true, isChecked: true),
        );
        expect(
          tester.getSemantics(h.taskBox('1.1')),
          isSemantics(hasCheckedState: true, isChecked: false),
        );

        await h.click(h.taskBox('1.1'));
        expect(
          tester.getSemantics(h.taskBox('1.1')),
          isSemantics(hasCheckedState: true, isChecked: true),
        );
        semantics.dispose();
      },
    );

    testWidgets('a semantics tap on the task box toggles it', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await wi362Pump(tester);
      final node = tester.getSemantics(h.taskBox('1.1'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      node.owner!.performAction(node.id, SemanticsAction.tap);
      await h.settle();

      expect(h.body, _d1Body.replaceFirst(_open, _done));
      expect(h.selectedKey, isNull);
      semantics.dispose();
    });
  });
}
