// WI #373 (C3, Spec #349 R26, R29, R36, R37, R68; rulings D13, L-C3-3): every
// key of A6's key map on the phone's `MindMapKeyTarget`, one row each on an
// iPad. A key acts on the selected node while the map's focus has the
// keyboard and no node is edited; the central node takes only the keys that
// make sense on it; link, closeMenu and the key hints are not the phone's;
// and a read-only map takes none. Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileEditorReadOnlyProvider;
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

Future<MobileMapRig> _ipad(
  WidgetTester tester, {
  List<Override> overrides = const [],
}) => pumpMobileMap(tester, size: MobileSize.iPad, overrides: overrides);

/// Presses [key] once with [mods] held.
Future<void> _press(
  MobileMapRig rig,
  LogicalKeyboardKey key, {
  bool meta = false,
  bool alt = false,
  bool shift = false,
  bool control = false,
}) async {
  final t = rig.tester;
  if (meta) await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  if (control) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  if (control) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  if (meta) await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await rig.settle();
}

/// Whether node [path] is drawn right of the central node.
bool _rightSide(MobileMapRig rig, String path) =>
    rig.rectOf(path).center.dx > rig.rectOf('c').center.dx;

void main() {
  holdFontFetches();

  group('the phone key target acts on the selected node', () {
    testWidgets('Option Return adds a sibling above in edit mode', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.enter, alt: true);

      expect(rig.editingKey, '3.1', reason: 'the new node takes the place');
      expect(rig.fieldText, isEmpty);
      expect(rig.textOf('3.2'), 'Belém Tower');
    }, variant: _ios);

    testWidgets('Shift Return adds a main branch in edit mode', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.enter, shift: true);

      expect(rig.editingKey, '5', reason: 'a last main branch');
      expect(rig.fieldText, isEmpty);
    }, variant: _ios);

    testWidgets('Option Tab adds a parent to the selected node', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final count = rig.nodeTexts().length;

      await _press(rig, LogicalKeyboardKey.tab, alt: true);

      expect(rig.nodeTexts(), hasLength(count + 1));
      expect(rig.textOf('3.1.0'), 'Belém Tower', reason: 'under the parent');
    }, variant: _ios);

    testWidgets('Delete deletes the selected node', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.delete);

      expect(rig.nodeTexts(), isNot(contains('Belém Tower')));
      expect(rig.textOf('3.1'), 'Miradouros');
    }, variant: _ios);

    testWidgets(
      'Option Backspace deletes the selected node and keeps its children',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('4.0');

        await _press(rig, LogicalKeyboardKey.backspace, alt: true);

        expect(rig.nodeTexts(), isNot(contains('Sintra')));
        expect(rig.nodeTexts(), contains('Pena Palace'));
      },
      variant: _ios,
    );

    testWidgets('Command Return edits the selected node', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.enter, meta: true);

      expect(rig.editingKey, '3.1');
      expect(rig.fieldText, 'Belém Tower');
      expect(rig.fieldFocused, isTrue);
      expect(rig.nodeTexts().length, 23, reason: 'no node added');
    }, variant: _ios);

    testWidgets('Command Return on the central node edits its title', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('c');

      await _press(rig, LogicalKeyboardKey.enter, meta: true);

      expect(rig.editingKey, 'c');
      expect(rig.fieldText, lisbonTitle);
    }, variant: _ios);

    testWidgets(
      'a printable key on the selected node starts its edit with it',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('3.1');

        await _press(rig, LogicalKeyboardKey.keyX);

        expect(rig.editingKey, '3.1');
        expect(rig.fieldText, 'x', reason: 'it replaces the text (R26)');
        expect(rig.textOf('3.1'), 'x');
      },
      variant: _ios,
    );

    testWidgets(
      'a printable key on the central node starts its title edit with it',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('c');

        await _press(rig, LogicalKeyboardKey.keyX);

        expect(rig.editingKey, 'c');
        expect(rig.fieldText, 'x');
        expect(rig.textOf('c'), lisbonTitle, reason: 'nothing set yet');
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
      },
      variant: _ios,
    );

    testWidgets('Up and Down select the neighbours of the selected node', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.arrowDown);
      expect(rig.selectedKey, '3.2');
      await _press(rig, LogicalKeyboardKey.arrowUp);
      await _press(rig, LogicalKeyboardKey.arrowUp);
      expect(rig.selectedKey, '3.0');
    }, variant: _ios);

    testWidgets('the arrow toward the central node selects the parent', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final toward = _rightSide(rig, '3.1')
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight;

      await _press(rig, toward);

      expect(rig.selectedKey, '3');
      expect(rig.editField, findsNothing);
    }, variant: _ios);

    testWidgets('an arrow selects a node and keeps it in view', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.0');
      final vp = rig.viewport()!;
      final visible = rig.visibleMapRect;
      // The next node is pushed below the visible map.
      final dy = visible.bottom + 150 - rig.rectOf('3.1').bottom;
      rig.viewportApi().set(
        MindMapViewport(offset: vp.offset + Offset(0, dy), zoom: vp.zoom),
      );
      await rig.settle();
      expect(rig.rectOf('3.1').top, greaterThan(visible.bottom));

      await _press(rig, LogicalKeyboardKey.arrowDown);

      expect(rig.selectedKey, '3.1');
      final card = rig.rectOf('3.1');
      expect(card.top, greaterThanOrEqualTo(visible.top - 1));
      expect(card.bottom, lessThanOrEqualTo(visible.bottom + 1));
    }, variant: _ios);

    testWidgets('Command Up and Command Down move the selected node', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.arrowUp, meta: true);
      expect(rig.textOf('3.0'), 'Belém Tower');
      expect(rig.textOf('3.1'), 'Tram 28');

      await _press(rig, LogicalKeyboardKey.arrowDown, meta: true);
      expect(rig.textOf('3.1'), 'Belém Tower');
    }, variant: _ios);

    testWidgets('Command arrow outward indents and the other way outdents', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final right = _rightSide(rig, '3.1');
      final outward = right
          ? LogicalKeyboardKey.arrowRight
          : LogicalKeyboardKey.arrowLeft;
      final inward = right
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight;

      await _press(rig, outward, meta: true);

      expect(rig.textOf('3.0.0'), 'Belém Tower', reason: 'under Tram 28');

      await _press(rig, inward, meta: true);

      expect(rig.textOf('3.1'), 'Belém Tower', reason: 'back out');
      expect(rig.nodeAt('3.0.0'), isNull);
    }, variant: _ios);

    testWidgets(
      'Command arrow on a main branch toward the centre switches its side',
      (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('3');
        final right = _rightSide(rig, '3');
        final inward = right
            ? LogicalKeyboardKey.arrowLeft
            : LogicalKeyboardKey.arrowRight;

        await _press(rig, inward, meta: true);

        expect(_rightSide(rig, '3'), !right, reason: 'the other side');
      },
      variant: _ios,
    );

    testWidgets('Shift Command T makes the selected node a task', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');

      await _press(rig, LogicalKeyboardKey.keyT, meta: true, shift: true);

      expect(rig.editorState.contentMd, contains('  - [ ] Belém Tower\n'));
    }, variant: _ios);

    testWidgets('Control Command T toggles the selected task done', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('1.1');
      expect(rig.editorState.contentMd, contains('[ ] Book by Friday'));

      await _press(rig, LogicalKeyboardKey.keyT, meta: true, control: true);

      expect(rig.editorState.contentMd, contains('[x] Book by Friday'));
    }, variant: _ios);

    testWidgets('Shift Command Z redoes what Command Z undid', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      await _press(rig, LogicalKeyboardKey.delete);
      await _press(rig, LogicalKeyboardKey.keyZ, meta: true);
      expect(rig.textOf('3.1'), 'Belém Tower');

      await _press(rig, LogicalKeyboardKey.keyZ, meta: true, shift: true);

      expect(rig.nodeTexts(), isNot(contains('Belém Tower')));
    }, variant: _ios);

    testWidgets('Option Command period folds the selected node siblings', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('2');
      expect(mapNode('2.0'), findsOneWidget);

      await _press(rig, LogicalKeyboardKey.period, alt: true, meta: true);

      expect(mapNode('2.0'), findsNothing, reason: 'folded');
      expect(mapNode('0.0'), findsNothing, reason: 'its siblings too');
      expect(rig.selectedKey, '2');
    }, variant: _ios);

    testWidgets('Command Option 0 zooms the map to fit', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final at = rig.viewport()!;
      rig.viewportApi().set(MindMapViewport(offset: at.offset, zoom: 2.5));
      await rig.settle();

      await _press(rig, LogicalKeyboardKey.digit0, meta: true, alt: true);

      expect(rig.viewport()!.zoom, lessThan(2.5), reason: 'fitted');
    }, variant: _ios);

    testWidgets('Command Shift equals zooms in', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final before = rig.viewport()!.zoom;

      await _press(rig, LogicalKeyboardKey.equal, meta: true, shift: true);

      expect(rig.viewport()!.zoom, greaterThan(before));
    }, variant: _ios);
  });

  group('the central node takes only the keys that fit it', () {
    testWidgets('Tab on the central node adds a main branch in edit mode', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('c');

      await _press(rig, LogicalKeyboardKey.tab);

      expect(rig.editingKey, '5', reason: 'a last main branch');
      expect(rig.fieldText, isEmpty);
    }, variant: _ios);

    for (final (name, key, mods) in <(String, LogicalKeyboardKey, int)>[
      ('Return', LogicalKeyboardKey.enter, 0),
      ('Backspace', LogicalKeyboardKey.backspace, 0),
      ('Delete', LogicalKeyboardKey.delete, 0),
      ('Option Backspace', LogicalKeyboardKey.backspace, 1),
      ('Option Tab', LogicalKeyboardKey.tab, 1),
      ('Option Return', LogicalKeyboardKey.enter, 1),
    ]) {
      testWidgets('$name on the central node changes nothing', (tester) async {
        final rig = await _ipad(tester);
        await rig.selectNode('c');
        final texts = rig.nodeTexts();
        final body = rig.editorState.contentMd;

        await _press(rig, key, alt: mods == 1);

        expect(rig.nodeTexts(), texts);
        expect(rig.editorState.contentMd, body);
        expect(rig.editingKey, isNull);
      }, variant: _ios);
    }

    testWidgets('Command Up on the central node moves nothing', (tester) async {
      final rig = await _ipad(tester);
      await rig.selectNode('c');
      final body = rig.editorState.contentMd;

      await _press(rig, LogicalKeyboardKey.arrowUp, meta: true);
      await _press(rig, LogicalKeyboardKey.arrowRight, meta: true);

      expect(rig.editorState.contentMd, body);
    }, variant: _ios);

    testWidgets('Option period on the central node folds every main branch', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('c');
      expect(mapNode('0'), findsOneWidget);

      await _press(rig, LogicalKeyboardKey.period, alt: true);

      expect(mapNode('0'), findsNothing, reason: 'every branch folded');
    }, variant: _ios);

    testWidgets('Shift Command T on the central node makes nothing a task', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('c');
      final body = rig.editorState.contentMd;

      await _press(rig, LogicalKeyboardKey.keyT, meta: true, shift: true);

      expect(rig.editorState.contentMd, body);
    }, variant: _ios);
  });

  group('keys that are not the phone map', () {
    testWidgets('Command L, Command slash and Esc leave the map as it is', (
      tester,
    ) async {
      final rig = await _ipad(tester);
      await rig.selectNode('3.1');
      final body = rig.editorState.contentMd;
      final at = rig.viewport()!;

      await _press(rig, LogicalKeyboardKey.keyL, meta: true);
      await _press(rig, LogicalKeyboardKey.slash, meta: true);
      await _press(rig, LogicalKeyboardKey.escape);

      expect(rig.editorState.contentMd, body);
      expect(rig.editingKey, isNull);
      expect(rig.selectedKey, '3.1');
      expect(rig.viewport()!.zoom, at.zoom);
      expect(rig.byKey('mobile-map-sheet'), findsOneWidget, reason: 'no menu');
    }, variant: _ios);

    testWidgets('no key acts on a map that is read only', (tester) async {
      final rig = await _ipad(
        tester,
        overrides: [
          mobileEditorReadOnlyProvider(mobileMapId).overrideWithValue(true),
        ],
      );
      await rig.selectNode('3.1');
      final texts = rig.nodeTexts();

      await _press(rig, LogicalKeyboardKey.delete);
      await _press(rig, LogicalKeyboardKey.tab);
      await _press(rig, LogicalKeyboardKey.keyX);

      expect(rig.nodeTexts(), texts);
      expect(rig.editingKey, isNull);
    }, variant: _ios);

    testWidgets('no key acts while nothing is selected', (tester) async {
      final rig = await _ipad(tester);
      final texts = rig.nodeTexts();

      await _press(rig, LogicalKeyboardKey.delete);
      await _press(rig, LogicalKeyboardKey.keyX);

      expect(rig.nodeTexts(), texts);
      expect(rig.editingKey, isNull);
    }, variant: _ios);
  });
}
