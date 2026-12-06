// WI #360 (A6, Spec #349 R31; boards D1, D4; pack 360 "+ add-child handle";
// ruling D14): the selected node shows a 22 x 22 "+" handle (Key
// `mind-map-add-handle`) centred vertically on its card, 4 px beyond its
// outer edge: right on right-side nodes and the central node, left on
// left-side ones. Not while editing. It has its own hover look; a click is
// Tab (AddChild in edit mode), and the handle takes the press, so no drag
// or pan starts and the selection does not change first. Sizes at 100%.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

void main() {
  holdFontFetches();

  group('AC20 the add handle (R31, D14)', () {
    testWidgets(
      'the selected node shows the add handle on its outer edge right for a right side node and left for a left side node',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.actualSize();
        expect(h.addHandle, findsNothing, reason: 'nothing selected');

        await h.select('1');
        expect(h.addHandle, findsOneWidget);
        var handle = tester.getRect(h.addHandle);
        var card = h.rectOf('1');
        expect(handle.width, closeTo(22, 0.5));
        expect(handle.height, closeTo(22, 0.5));
        expect(handle.left, closeTo(card.right + 4, 1), reason: 'right side');
        expect(handle.center.dy, closeTo(card.center.dy, 2.5));

        await h.select('3');
        expect(h.addHandle, findsOneWidget, reason: 'only the selected node');
        handle = tester.getRect(h.addHandle);
        card = h.rectOf('3');
        expect(handle.right, closeTo(card.left - 4, 1), reason: 'left side');
        expect(handle.center.dy, closeTo(card.center.dy, 2.5));

        await h.select('c');
        handle = tester.getRect(h.addHandle);
        card = h.rectOf('c');
        expect(handle.left, closeTo(card.right + 4, 1), reason: 'central');

        await h.select('1');
        await h.press(LogicalKeyboardKey.enter, wi360Meta);
        expect(h.editingKey, '1');
        expect(h.addHandle, findsNothing, reason: 'not while editing');
      },
    );

    testWidgets(
      'hovering the add handle changes its look and leaving puts it back',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.actualSize();
        await h.select('1');
        expect(h.addHandle, findsOneWidget);
        final rect = tester.getRect(h.addHandle);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: h.emptyPoint());
        await h.settle();
        final idle = await h.pixels(rect);

        await mouse.moveTo(rect.center);
        await h.settle();
        final hovered = await h.pixels(rect);
        expect(listEquals(hovered, idle), isFalse, reason: 'a hover look');

        await mouse.moveTo(h.emptyPoint());
        await h.settle();
        final left = await h.pixels(rect);
        expect(listEquals(left, idle), isTrue, reason: 'back to the idle look');
      },
    );

    testWidgets(
      'clicking the add handle adds a child in edit mode without a drag or a selection change first',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.actualSize();
        await h.select('1');
        final count = h.nodeCount;
        final seen = <List<int>?>[];
        h.container.listen<List<int>?>(
          mindMapControllerProvider(h.noteId).select((s) => s.selection),
          (_, next) => seen.add(next),
        );
        expect(h.addHandle, findsOneWidget);

        await tester.tap(h.addHandle, kind: PointerDeviceKind.mouse);
        await h.settle();

        expect(h.nodeCount, count + 1);
        expect(h.editingKey, '1.2');
        expect(h.ms.editing!.isNew, isTrue);
        expect(h.fieldText, '');
        expect(h.fieldFocused, isTrue);
        expect(seen, [
          [1, 2],
        ], reason: 'straight to the new child, never cleared first');
      },
    );

    testWidgets(
      'a drag that starts on the add handle moves neither the map nor the node',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.actualSize();
        await h.select('1');
        expect(h.addHandle, findsOneWidget);
        final before = h.viewport;
        final card = h.rectOf('1');
        final count = h.nodeCount;

        final drag = await tester.startGesture(
          tester.getCenter(h.addHandle),
          kind: PointerDeviceKind.mouse,
        );
        for (var i = 0; i < 6; i++) {
          await drag.moveBy(const Offset(12, 8));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await drag.up();
        await h.settle();

        expect(h.viewport, before, reason: 'the handle took the press: no pan');
        expect(h.rectOf('1'), card);
        expect(h.selectedKey, anyOf('1', '1.2'));
        expect(h.nodeCount, anyOf(count, count + 1));
        expect(
          h.addHandle.evaluate().length + h.editField.evaluate().length,
          1,
        );
      },
    );
  });
}
