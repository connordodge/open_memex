// WI #373 (C3, Spec #349 R29, R68; rulings D13, L-C3-3): an iPad's
// hardware keyboard on the phone map. A6's one key map (`MindMapKeyMap`,
// D13) is mounted in the map's focus with the phone's `MindMapKeyTarget`:
// with a node selected and none edited, Tab adds a child and Return a
// sibling below (both in edit mode), ⌥. folds, ⌫ deletes (a held ⌫ deletes
// one node: create, delete and fold keys ignore repeats), ⌘Z undoes. ⌘K is
// never bound (the map ignores it); ⌘2 and ⌘1 switch Text and Map view (the
// phone's own Actions). Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _tab = LogicalKeyboardKey.tab;
const _enter = LogicalKeyboardKey.enter;
const _backspace = LogicalKeyboardKey.backspace;

Future<MobileMapRig> _ipad(WidgetTester tester) =>
    pumpMobileMap(tester, size: MobileSize.iPad);

void main() {
  holdFontFetches();

  group('AC23 iPad hardware keys', () {
    testWidgets(
      'on an iPad Tab adds a child in edit mode and Return then adds a sibling below in edit mode',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('2.0');

        await rig.press(_tab);

        expect(rig.editingKey, '2.0.2', reason: 'a last child');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        await rig.type('Queue early');
        await rig.press(_enter);
        expect(rig.editField, findsNothing, reason: 'Return ends the edit');
        expect(rig.selectedKey, '2.0.2');
        expect(rig.textOf('2.0.2'), 'Queue early');

        await rig.press(_enter);

        expect(rig.editingKey, '2.0.3', reason: 'a sibling below');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.textOf('2.0.2'), 'Queue early');
      },
      variant: _ios,
    );

    testWidgets('on an iPad Option period folds the selected node', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('2.0');
      expect(mapNode('2.0.0'), findsOneWidget);

      await rig.press(LogicalKeyboardKey.period, alt: true);

      expect(mapNode('2.0.0'), findsNothing, reason: 'folded');
      expect(mapNode('2.0.1'), findsNothing);
      expect(rig.selectedKey, '2.0');
      expect(rig.ms().undoLabel, isNotNull, reason: 'an undo step');
      expect(rig.editField, findsNothing, reason: 'not an edit');
    }, variant: _ios);

    testWidgets(
      'on an iPad Backspace deletes the selected node and Cmd Z undoes the delete',
      (tester) async {
        final rig = await _ipad(tester);
        final texts = rig.nodeTexts();
        await rig.selectNode('3.1');

        await rig.press(_backspace);

        expect(rig.nodeTexts(), isNot(contains('Belém Tower')));
        expect(rig.nodeTexts(), hasLength(texts.length - 1));

        await rig.press(LogicalKeyboardKey.keyZ, meta: true);

        expect(rig.nodeTexts(), texts);
        expect(rig.textOf('3.1'), 'Belém Tower');
      },
      variant: _ios,
    );

    testWidgets('on an iPad a held Backspace deletes exactly one node', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      final texts = rig.nodeTexts();
      await rig.selectNode('3.1');

      await tester.sendKeyDownEvent(_backspace);
      await rig.settle();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(_backspace);
        await rig.settle();
      }
      await tester.sendKeyUpEvent(_backspace);
      await rig.settle();

      expect(rig.nodeTexts(), hasLength(texts.length - 1));
      expect(rig.nodeTexts(), isNot(contains('Belém Tower')));
      expect(rig.nodeTexts(), contains('See'), reason: 'the parent stays');
      expect(rig.nodeTexts(), contains('Tram 28'));
    }, variant: _ios);

    testWidgets(
      'on an iPad Cmd K is ignored by the map while its keys act on the selected node',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('2.1');
        await rig.press(_tab);
        expect(rig.editingKey, '2.1.0', reason: 'the key map acts');
        await rig.type('Ginjinha');
        await rig.press(_enter);
        expect(rig.selectedKey, '2.1.0');
        final texts = rig.nodeTexts();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        final handled = await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await rig.settle();

        expect(handled, isFalse, reason: 'Cmd K is never bound');
        expect(rig.nodeTexts(), texts);
        expect(rig.selectedKey, '2.1.0');
        expect(rig.editField, findsNothing);
      },
      variant: _ios,
    );

    testWidgets('on an iPad Cmd 2 shows Text view and Cmd 1 Map view', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('2.1');
      expect(rig.view.hitTestable(), findsOneWidget);
      final loads = rig.loadsOf(mobileMapId);

      await rig.press(LogicalKeyboardKey.digit2, meta: true);

      expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');

      await rig.press(LogicalKeyboardKey.digit1, meta: true);

      expect(rig.view.hitTestable(), findsOneWidget, reason: 'Map view');
      expect(rig.loadsOf(mobileMapId), loads, reason: 'no load (D10)');
    }, variant: _ios);

    testWidgets(
      'on an iPad Cmd 0 shows actual size Cmd equals and Cmd minus zoom and Shift Cmd 8 centres the selection on the phone viewport',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('2.1');
        final at = rig.viewport()!;
        rig.viewportApi().set(MindMapViewport(offset: at.offset, zoom: 0.5));
        await rig.settle();

        await rig.press(LogicalKeyboardKey.digit0, meta: true);
        expect(rig.viewport()!.zoom, closeTo(1, 0.001), reason: 'actual size');

        await rig.press(LogicalKeyboardKey.equal, meta: true);
        final zoomedIn = rig.viewport()!.zoom;
        expect(zoomedIn, greaterThan(1), reason: 'zoom in');

        await rig.press(LogicalKeyboardKey.minus, meta: true);
        expect(rig.viewport()!.zoom, lessThan(zoomedIn), reason: 'zoom out');

        // Push the selection off centre, then centre on it.
        final now = rig.viewport()!;
        rig.viewportApi().set(
          MindMapViewport(
            offset: now.offset + const Offset(-200, 120),
            zoom: now.zoom,
          ),
        );
        await rig.settle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await rig.press(LogicalKeyboardKey.digit8, meta: true);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await rig.settle();
        final visible = rig.visibleMapRect;
        final card = rig.rectOf('2.1');
        expect(card.center.dx, closeTo(visible.center.dx, 2), reason: 'centred');
        expect(card.center.dy, closeTo(visible.center.dy, 2), reason: 'centred');
        expect(rig.editField, findsNothing);
        expect(rig.patches(), isEmpty, reason: 'the viewport saves nothing');
      },
      variant: _ios,
    );

    testWidgets('on an iPad the map keys do not act while a node is edited', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      await rig.press(_tab);
      expect(rig.editingKey, '3.1.0');
      await rig.type('Lift');
      final texts = rig.nodeTexts();

      await rig.press(_backspace);

      expect(rig.nodeTexts(), hasLength(texts.length), reason: 'no delete');
      expect(rig.editingKey, '3.1.0');
    }, variant: _ios);
  });
}
