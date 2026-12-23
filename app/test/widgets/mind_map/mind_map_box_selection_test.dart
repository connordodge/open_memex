// Map view pointer selection: a mouse drag on empty space draws a selection
// box that selects every node it touches, ⇧-click adds or removes a node,
// Delete deletes a multi-selection as one undo step, and in the edit field
// a double-click selects a word and a triple-click the whole text. Board
// D1's map through A5's pump (see mind_map_pump.dart for the node keys).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

Finder get _box => find.byKey(const Key('mind-map-selection-box'));

List<String> _seeChildren(MindMapHarness h) => [
  for (final n in h.ms.doc.central.children[3].children) n.text,
];

/// A mouse drag from an empty point beside Tram 28 (3.0) to the middle of
/// Belém Tower (3.1): the box touches those two cards only.
Future<void> _boxTramAndTower(MindMapHarness h, {bool shift = false}) async {
  final tester = h.tester;
  final tram = h.rectOf('3.0');
  final tower = h.rectOf('3.1');
  final right = tram.center.dx > h.rectOf('c').center.dx;
  final from = Offset(right ? tram.right + 30 : tram.left - 30, tram.top - 4);
  for (final k in h.nodeKeys) {
    expect(h.rectOf(k).contains(from), isFalse, reason: 'starts off $k');
  }
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump();
  await g.moveTo(Offset(tower.center.dx, tower.center.dy));
  await tester.pump();
  expect(_box, findsOneWidget, reason: 'the box shows while dragging');
  await g.up();
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await h.settle();
}

/// [count] mouse clicks at [at], 40 ms apart.
Future<void> _clicks(WidgetTester tester, Offset at, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 40));
  }
  await tester.pump();
}

/// The global point of the edit field's text at [offset].
Offset _textPoint(MindMapHarness h, int offset) {
  final state = h.tester.state<EditableTextState>(h.editText);
  final editable = state.renderEditable;
  final caret = editable.getLocalRectForCaret(TextPosition(offset: offset));
  return editable.localToGlobal(caret.center);
}

void main() {
  holdFontFetches();

  group('the selection box', () {
    testWidgets(
      'a mouse drag on empty space selects the nodes the box touches and never pans',
      (tester) async {
        final h = await pumpMindMap(tester);
        final before = h.viewport!;

        await _boxTramAndTower(h);

        expect(_box, findsNothing, reason: 'gone on release');
        expect(h.ms.multiSelection, [
          [3, 0],
          [3, 1],
        ]);
        expect(h.ms.selection, [3, 0]);
        expect(h.viewport!.offset, before.offset);
        expect(h.viewport!.zoom, before.zoom);
      },
    );

    testWidgets('Delete deletes every selected node as one undo step', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(_seeChildren(h), ['Tram 28', 'Belém Tower', 'Miradouros']);
      await _boxTramAndTower(h);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await h.settle();

      expect(_seeChildren(h), ['Miradouros']);
      expect(h.ms.multiSelection, isEmpty);
      expect(h.ms.undoLabel, 'Delete 2 nodes');

      h.map.undo();
      await h.settle();
      expect(_seeChildren(h), ['Tram 28', 'Belém Tower', 'Miradouros']);
    });

    testWidgets('a click on empty space clears the multi-selection', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _boxTramAndTower(h);
      expect(h.ms.multiSelection, hasLength(2));

      await h.tapEmpty();

      expect(h.ms.multiSelection, isEmpty);
      expect(h.ms.selection, isNull);
    });

    testWidgets('a click on one node leaves only that node selected', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _boxTramAndTower(h);

      await h.tapNode('4');

      expect(h.ms.multiSelection, isEmpty);
      expect(h.ms.selection, [4]);
    });

    testWidgets('a ⇧ drag adds the boxed nodes to the selection', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.tapNode('4');

      await _boxTramAndTower(h, shift: true);

      expect(h.ms.multiSelection, [
        [3, 0],
        [3, 1],
        [4],
      ]);
    });
  });

  group('⇧-click', () {
    testWidgets('adds a node to the selection and a second ⇧-click takes it '
        'out', (tester) async {
      final h = await pumpMindMap(tester);
      await h.tapNode('1');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await h.tapNode('2');
      expect(h.ms.multiSelection, [
        [1],
        [2],
      ]);
      expect(h.ms.selection, [2], reason: 'the keys act on the added node');

      // Past the double-click timeout: a second click, not a double-click.
      await tester.pump(const Duration(milliseconds: 400));
      await h.tapNode('2');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(h.ms.multiSelection, isEmpty);
      expect(h.ms.selection, [1]);
    });
  });

  group('panning', () {
    testWidgets('a mouse drag on the central node pans the map', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      final before = h.viewport!.offset;

      await tester.dragFrom(
        h.rectOf('c').center,
        const Offset(80, 30),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();

      expect(h.viewport!.offset.dx, closeTo(before.dx + 80, 1));
      expect(h.viewport!.offset.dy, closeTo(before.dy + 30, 1));
      expect(h.ms.multiSelection, isEmpty);
    });
  });

  group('the edit field', () {
    testWidgets('a double-click selects the word under the pointer', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.doubleClick('3.1');
      expect(h.fieldText, 'Belém Tower');

      await _clicks(tester, _textPoint(h, 8), 2);

      expect(
        h.fieldSelection,
        const TextSelection(baseOffset: 6, extentOffset: 11),
      );
      expect(h.ms.editing, isNotNull, reason: 'still editing');
    });

    testWidgets('a triple-click selects the whole text', (tester) async {
      final h = await pumpMindMap(tester);
      await h.doubleClick('3.1');

      await _clicks(tester, _textPoint(h, 2), 3);

      expect(
        h.fieldSelection,
        const TextSelection(baseOffset: 0, extentOffset: 11),
      );
      expect(h.ms.editing, isNotNull, reason: 'still editing');
    });

    testWidgets('a single click puts the caret where it is pressed', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.doubleClick('3.1');

      await _clicks(tester, _textPoint(h, 3), 1);

      expect(h.fieldSelection.isCollapsed, isTrue);
      expect(h.fieldSelection.baseOffset, 3);
    });
  });
}
