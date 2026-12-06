// WI #369 (B7, Spec #349 R82, R83; design pack packs/369.md, board X1 cell
// 01): the contracts of canvas selection the first tests leave unpinned.
// - CanvasSelection.clickNode / secondaryClickNode: Shift toggles, a plain
//   click selects alone, either clears an edge selection; a right-click keeps
//   a selection the card is in and selects it alone otherwise.
// - canvasNodeMenuRect: centred 8 px under the card; flips left near the
//   right window edge, right near the left edge, above near the bottom; the
//   exact-fit boundaries do not flip.
// - The node menu rows highlight under the mouse (surface4) and not away from
//   it; Escape closes the menu; a press elsewhere closes it and removes
//   nothing.
// - A double click is two primary presses on the same card within the
//   double-tap timeout and slop: a press on another card, a press after the
//   timeout, a press far away, a right-click between and a drag between are
//   not.
// Every widget test runs on macOS (desktop only).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/canvas_state.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/canvas/canvas_node_menu.dart';

import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

const _wi369Window = Size(800, 600);

/// The fill of the menu row under [key] (its Container's BoxDecoration).
Color? _wi369RowFill(WidgetTester tester, Key key) {
  final container = tester.widget<Container>(
    find
        .descendant(of: find.byKey(key), matching: find.byType(Container))
        .first,
  );
  return (container.decoration as BoxDecoration?)?.color;
}

void main() {
  group('CanvasSelection clicks', () {
    test(
      'a plain click selects the card alone and clears an edge selection',
      () {
        const before = CanvasSelection(
          selectedNodeIds: {'a', 'b'},
          selectedEdgeId: null,
        );
        expect(before.clickNode('c', shift: false).selectedNodeIds, {'c'});
        expect(before.clickNode('a', shift: false).selectedNodeIds, {'a'});

        final onEdge = CanvasSelection.empty.withEdge('l1');
        final after = onEdge.clickNode('a', shift: false);
        expect(after.selectedNodeIds, {'a'});
        expect(after.selectedEdgeId, isNull);
      },
    );

    test('a Shift click toggles the card and clears an edge selection', () {
      const before = CanvasSelection(selectedNodeIds: {'a'});
      expect(before.clickNode('b', shift: true).selectedNodeIds, {'a', 'b'});
      expect(before.clickNode('a', shift: true).selectedNodeIds, isEmpty);
      expect(before.selectedNodeIds, {'a'}, reason: 'the old value is kept');

      final onEdge = CanvasSelection.empty.withEdge('l1');
      final after = onEdge.clickNode('a', shift: true);
      expect(after.selectedNodeIds, {'a'});
      expect(after.selectedEdgeId, isNull);
    });

    test('a right click keeps a selection the card is in and selects it alone otherwise', () {
      const multi = CanvasSelection(selectedNodeIds: {'a', 'b'});
      expect(multi.secondaryClickNode('b').selectedNodeIds, {'a', 'b'});
      expect(multi.secondaryClickNode('c').selectedNodeIds, {'c'});

      final onEdge = CanvasSelection.empty.withEdge('l1');
      final after = onEdge.secondaryClickNode('a');
      expect(after.selectedNodeIds, {'a'});
      expect(after.selectedEdgeId, isNull);
    });
  });

  group('node menu placement', () {
    const card = Size(168, 44);

    test('the menu is centred 8 px under the card', () {
      final rect = canvasNodeMenuRect(
        const Offset(100, 100) & card,
        _wi369Window,
      );
      expect(rect, const Offset(86, 152) & const Size(196, 66));
    });

    test('a menu that ends exactly on the right window edge does not flip', () {
      // Centre 702: left 604, right 800.
      final fits = canvasNodeMenuRect(
        const Offset(618, 100) & card,
        _wi369Window,
      );
      expect(fits.left, 604);
      expect(fits.right, 800);

      // Half a pixel further and it flips: its right edge is the card's.
      final flips = canvasNodeMenuRect(
        const Offset(618.5, 100) & card,
        _wi369Window,
      );
      expect(flips.right, 618.5 + 168);
      expect(flips.left, 618.5 + 168 - 196);
    });

    test(
      'a card past the right window edge keeps the menu inside the window',
      () {
        final rect = canvasNodeMenuRect(
          const Offset(700, 100) & card,
          _wi369Window,
        );
        expect(rect.right, 800);
        expect(rect.left, 604);
      },
    );

    test('a card near the left window edge flips the menu right with its left edge on the card', () {
      final rect = canvasNodeMenuRect(
        const Offset(4, 100) & card,
        _wi369Window,
      );
      expect(rect.left, 4);
      expect(rect.top, 152);

      final past = canvasNodeMenuRect(
        const Offset(-20, 100) & card,
        _wi369Window,
      );
      expect(past.left, 0, reason: 'kept inside the window');
    });

    test(
      'a menu that starts exactly on the left window edge does not flip',
      () {
        // Centre 98: left 0.
        final rect = canvasNodeMenuRect(
          const Offset(14, 100) & card,
          _wi369Window,
        );
        expect(rect.left, 0);
      },
    );

    test('a card near the bottom opens the menu above it and an exact fit stays below', () {
      final above = canvasNodeMenuRect(
        const Offset(100, 500) & card,
        _wi369Window,
      );
      expect(above.top, 500 - 8 - 66);
      expect(above.left, 86);

      // Card bottom 526: the menu ends exactly on the window's bottom.
      final fits = canvasNodeMenuRect(
        const Offset(100, 482) & card,
        _wi369Window,
      );
      expect(fits.top, 534);
      expect(fits.bottom, 600);
    });
  });

  group('node menu interaction', () {
    testWidgets('a menu row highlights under the mouse and not away from it', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.reading);
      expect(r.menu, findsOneWidget);
      const open = Key('canvas-node-menu-open');
      const remove = Key('canvas-node-menu-remove');
      expect(_wi369RowFill(tester, open), isNull);
      expect(_wi369RowFill(tester, remove), isNull);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.moveTo(tester.getCenter(r.menuOpen));
      await tester.pump();
      expect(_wi369RowFill(tester, open), OmColors.surface4);
      expect(_wi369RowFill(tester, remove), isNull);

      await mouse.moveTo(tester.getCenter(r.menuRemove));
      await tester.pump();
      expect(_wi369RowFill(tester, open), isNull);
      expect(_wi369RowFill(tester, remove), OmColors.surface4);

      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(_wi369RowFill(tester, open), isNull);
      expect(_wi369RowFill(tester, remove), isNull);
    }, variant: macOnly);

    testWidgets('Escape closes the node menu and removes nothing', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.reading);
      expect(r.menu, findsOneWidget);

      await r.press(LogicalKeyboardKey.escape);
      expect(r.menu, findsNothing);
      expect(r.selectedIds(), {W369.reading});
      expect(r.canvas.removes, isEmpty);
    }, variant: macOnly);

    testWidgets('a press outside the node menu closes it and removes nothing', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.reading);
      expect(r.menu, findsOneWidget);

      await tester.tapAt(r.emptyPoint(), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(r.menu, findsNothing);
      expect(r.canvas.removes, isEmpty);
      expect(r.tabs.navigated, isEmpty);
    }, variant: macOnly);

    testWidgets('Open note closes the node menu', (tester) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.reading);
      await tester.tap(r.menuOpen);
      await r.land();
      expect(r.menu, findsNothing);
      expect(r.tabs.navigated, [
        const CanvasTab(W369.board, zoomedNoteId: W369.reading),
      ]);
    }, variant: macOnly);

    testWidgets('Remove from canvas closes the node menu', (tester) async {
      final r = await pumpWi369(tester);
      await r.rightClick(W369.inbox);
      await tester.tap(r.menuRemove);
      await r.land();
      expect(r.menu, findsNothing);
      expect(r.canvas.removes, hasLength(1));
    }, variant: macOnly);
  });

  group('double click detection', () {
    testWidgets('presses on two different cards are not a double click', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      await tester.tapAt(
        tester.getCenter(r.node(W369.reading)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(
        tester.getCenter(r.node(W369.inbox)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(r.tabs.navigated, isEmpty);
      expect(r.selectedIds(), {W369.inbox});
    }, variant: macOnly);

    testWidgets(
      'two presses on one card further apart than the double tap timeout are not a double click',
      (tester) async {
        final r = await pumpWi369(tester);
        final at = tester.getCenter(r.node(W369.reading));
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump();
        expect(r.tabs.navigated, isEmpty);

        // Just inside the timeout it is one.
        await r.pause();
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump(kDoubleTapTimeout - const Duration(milliseconds: 20));
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump();
        expect(r.tabs.navigated, [
          const CanvasTab(W369.board, zoomedNoteId: W369.reading),
        ]);
      },
      variant: macOnly,
    );

    testWidgets(
      'two presses on one card further apart than the double tap slop are not a double click',
      (tester) async {
        final r = await pumpWi369(tester);
        final topLeft = tester.getTopLeft(r.node(W369.reading));
        // Left end and right end of the card, clear of its link handle.
        await tester.tapAt(
          topLeft + const Offset(6, 22),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(
          topLeft + const Offset(140, 22),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(r.tabs.navigated, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets('a right click between two presses ends the double click', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      final at = tester.getCenter(r.node(W369.reading));
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 20));
      await r.rightClick(W369.reading);
      await r.press(LogicalKeyboardKey.escape);
      expect(r.menu, findsNothing);

      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(r.tabs.navigated, isEmpty);
    }, variant: macOnly);

    testWidgets('a drag between two presses ends the double click', (
      tester,
    ) async {
      final r = await pumpWi369(tester);
      final at = tester.getCenter(r.node(W369.reading));
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await r.pause();

      // Press, drag, release: the press starts a chain, the drag ends it.
      final gesture = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(10, 6));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 20));

      await tester.tapAt(
        tester.getCenter(r.node(W369.reading)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(r.tabs.navigated, isEmpty);
      await tester.pump(const Duration(seconds: 1));
    }, variant: macOnly);
  });
}
