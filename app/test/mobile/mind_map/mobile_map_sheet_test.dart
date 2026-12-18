// WI #372 (C2, Spec #349 R54, R55, R61; boards P2, P7; pack 372 "Selection
// sheet"): the one-row selection sheet (Key `mobile-map-sheet`) shows the
// node, `in <parent>` (`central idea` on the central node) and four 56×48
// buttons; `+ Child`, `+ Sibling` and `⋯` ask the slots (disabled while
// unwired), `+ Sibling` is disabled on the central node and Fold on a leaf;
// the tab bar hides while a node is selected; Fold saves once through the
// editor (`mind_map`, one undo step), a fold undone inside the debounce saves
// nothing; a read-only note takes no edits and a server without mind maps
// refuses them with the phone's write-error alert.
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_slots.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _buttons = {
  'mobile-map-sheet-child': '+ Child',
  'mobile-map-sheet-sibling': '+ Sibling',
  'mobile-map-sheet-fold': 'Fold',
  'mobile-map-sheet-more': null,
};

/// The colour of [label] in the sheet button [key].
Color? _labelInk(MobileMapRig rig, String key, String label) =>
    rig.inkOf(find.byKey(Key(key)), label);

/// Expects the sheet button [key] drawn and announced disabled (pack 372:
/// glyph and label fg3).
void _expectDisabled(WidgetTester tester, MobileMapRig rig, String key) {
  final label = _buttons[key];
  if (label != null) {
    expect(_labelInk(rig, key, label), OmColors.fg3, reason: '$key fg3');
  }
  expect(
    semanticsEnabled(tester, find.byKey(Key(key))),
    Tristate.isFalse,
    reason: '$key is announced disabled',
  );
}

/// Expects the sheet button [key] drawn and announced enabled.
void _expectEnabled(WidgetTester tester, MobileMapRig rig, String key) {
  final label = _buttons[key];
  if (label != null) {
    expect(_labelInk(rig, key, label), OmColors.fg0, reason: '$key fg0');
  }
  expect(
    semanticsEnabled(tester, find.byKey(Key(key))),
    Tristate.isTrue,
    reason: '$key is announced enabled',
  );
}

/// Whether the shell's tab bar shows.
bool _tabBarShown() =>
    find.byType(MobileTabBar).hitTestable().evaluate().isNotEmpty;

/// The `mind_map.collapsed` of [patch].
Object? _collapsed(Map<String, Object?> patch) =>
    (patch['mind_map']! as Map<String, Object?>)['collapsed'];

void main() {
  holdFontFetches();

  group('AC8 the selection sheet', () {
    testWidgets(
      'the sheet shows the node name its parent and four 56 by 48 buttons',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(rig.sheet, findsNothing, reason: 'no selection, no sheet');
        await rig.selectNode('2.0');

        expect(rig.sheet.hitTestable(), findsOneWidget);
        final texts = rig.textsUnder(rig.sheet);
        expect(texts, contains('Pastéis de nata'));
        expect(texts, contains('in Eat & drink'));
        final sheet = tester.getRect(rig.sheet);
        expect(sheet.width, closeTo(390, 0.5), reason: 'full width');
        Rect? previous;
        for (final key in _buttons.keys) {
          final r = tester.getRect(find.byKey(Key(key)));
          expect(r.width, closeTo(56, 0.5), reason: '$key width');
          expect(r.height, closeTo(48, 0.5), reason: '$key height');
          expect(r.top, closeTo(sheet.top + 11, 1), reason: '$key y11');
          if (previous != null) {
            expect(r.left - previous.right, closeTo(6, 0.5), reason: 'gap');
          }
          previous = r;
        }
        expect(previous!.right, closeTo(sheet.right - 12, 1), reason: 'x322');
        for (final key in _buttons.keys) {
          if (_buttons[key] != null) {
            expect(
              rig.textsUnder(find.byKey(Key(key))),
              contains(_buttons[key]),
            );
          }
        }

        // A main branch is "in" the map's title (lead default).
        await rig.selectNode('2');
        expect(rig.textsUnder(rig.sheet), contains('Eat & drink'));
        expect(rig.textsUnder(rig.sheet), contains('in Trip to Lisbon'));
      },
      variant: _ios,
    );

    testWidgets(
      'on the central node the sheet reads central idea and Sibling is disabled',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(tester, overrides: log.overrides());
        await rig.selectNode('c');

        expect(rig.ms().selection, isEmpty);
        final texts = rig.textsUnder(rig.sheet);
        expect(texts, contains('Trip to Lisbon'));
        expect(texts, contains('central idea'));
        _expectDisabled(tester, rig, 'mobile-map-sheet-sibling');
        _expectEnabled(tester, rig, 'mobile-map-sheet-child');
        _expectEnabled(tester, rig, 'mobile-map-sheet-fold');

        await tester.tap(find.byKey(const Key('mobile-map-sheet-sibling')));
        await rig.settle();
        expect(log.edits, isEmpty, reason: 'disabled: no call');

        await rig.tapKey('mobile-map-sheet-child');
        expect(log.edits, ['addChild:$mobileMapId:']);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('Fold is disabled on a leaf', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('2.1');
      expect(rig.ms().selection, [2, 1]);
      _expectDisabled(tester, rig, 'mobile-map-sheet-fold');
      final viewState = rig.ms().viewState;

      await tester.tap(find.byKey(const Key('mobile-map-sheet-fold')));
      await rig.settle();
      await rig.fireDebounce();

      expect(rig.ms().viewState, viewState);
      expect(rig.ms().canUndo, isFalse);
      expect(rig.patches(), isEmpty);

      // A node with children: Fold is enabled.
      await rig.selectNode('2.0');
      _expectEnabled(tester, rig, 'mobile-map-sheet-fold');
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'with both slots null Child Sibling and More are disabled and call nothing',
      (tester) async {
        final semantics = tester.ensureSemantics();
        // #373 and #374 fill the edit and menu slots by default: pin both
        // null here (TEST-CHANGE).
        final rig = await pumpMobileMap(
          tester,
          overrides: MobileMapSlotLog().overrides(edit: false, menu: false),
        );
        await rig.selectNode('2.0');
        final body = rig.editorState.contentMd;
        for (final key in [
          'mobile-map-sheet-child',
          'mobile-map-sheet-sibling',
          'mobile-map-sheet-more',
        ]) {
          _expectDisabled(tester, rig, key);
          await tester.tap(find.byKey(Key(key)));
          await rig.settle();
          expect(tester.takeException(), isNull, reason: key);
          expect(rig.ms().selection, [2, 0], reason: key);
        }
        await rig.fireDebounce();
        expect(rig.editorState.contentMd, body);
        expect(rig.patches(), isEmpty);
        expect(rig.nodeKeys, isNot(contains('2.0.2')), reason: 'no node added');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'with the slots set Child Sibling and More call them for the selected node',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(tester, overrides: log.overrides());
        await rig.selectNode('2.0');
        for (final key in [
          'mobile-map-sheet-child',
          'mobile-map-sheet-sibling',
          'mobile-map-sheet-more',
        ]) {
          _expectEnabled(tester, rig, key);
        }

        await rig.tapKey('mobile-map-sheet-child');
        await rig.tapKey('mobile-map-sheet-sibling');
        await rig.tapKey('mobile-map-sheet-more');

        expect(log.edits, [
          'addChild:$mobileMapId:2.0',
          'addSibling:$mobileMapId:2.0',
        ]);
        expect(log.menus, ['menu:$mobileMapId:2.0']);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'only the edit slot set enables Child and Sibling but not More',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(
          tester,
          overrides: log.overrides(menu: false),
        );
        await rig.selectNode('2.0');
        _expectEnabled(tester, rig, 'mobile-map-sheet-child');
        _expectEnabled(tester, rig, 'mobile-map-sheet-sibling');
        _expectDisabled(tester, rig, 'mobile-map-sheet-more');
        expect(find.byKey(const Key('mobile-map-more')), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC9 the tab bar hides while a node is selected', () {
    testWidgets(
      'the tab bar hides while a node is selected and returns when the selection clears',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(_tabBarShown(), isTrue, reason: 'P8: no selection');

        await rig.selectNode('2.0');
        expect(_tabBarShown(), isFalse, reason: 'P2: a node selected');
        expect(rig.sheet.hitTestable(), findsOneWidget);

        await tester.tapAt(rig.emptyPoint(min: 30));
        await rig.settle();
        expect(rig.ms().selection, isNull);
        expect(_tabBarShown(), isTrue, reason: 'back once nothing selected');
        expect(rig.sheet.hitTestable(), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('mobileMapChromeHiddenProvider true hides the tab bar', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      expect(_tabBarShown(), isTrue);

      rig.read(mobileMapChromeHiddenProvider.notifier).state = true;
      await rig.settle();
      expect(_tabBarShown(), isFalse, reason: '#375 drags hide it');

      rig.read(mobileMapChromeHiddenProvider.notifier).state = false;
      await rig.settle();
      expect(_tabBarShown(), isTrue);
    }, variant: _ios);

    testWidgets(
      'leaving the map with a node selected shows the tab bar again',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        expect(_tabBarShown(), isFalse);

        await rig.tapKey('mobile-nav-back');

        expect(rig.view, findsNothing);
        expect(
          _tabBarShown(),
          isTrue,
          reason: 'the Notes list has its tab bar',
        );
      },
      variant: _ios,
    );
  });

  group('AC10 Fold saves once through the editor', () {
    testWidgets(
      'Fold hides the descendants shows the badge and sends one PATCH with collapsed and the stored body and one undo step',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        final stored = rig.notes.notes[mobileMapId]!.body;
        await rig.selectNode('2.0');
        expect(mapNode('2.0.0'), findsOneWidget);
        expect(
          rig.textsUnder(find.byKey(const Key('mobile-map-sheet-fold'))),
          contains('Fold'),
        );

        await rig.tapFold();

        expect(mapNode('2.0.0'), findsNothing, reason: 'descendants hidden');
        expect(mapNode('2.0.1'), findsNothing);
        expect(
          rig.labelOf('2.0'),
          'Pastéis de nata, level 2, folded, 2 hidden',
          reason: 'the +2 badge',
        );
        expect(
          rig.textsUnder(find.byKey(const Key('mobile-map-sheet-fold'))),
          contains('Unfold'),
          reason: 'a folded node reads Unfold (lead default)',
        );
        expect(rig.patches(), isEmpty, reason: 'inside the debounce');

        await rig.fireDebounce();

        final patches = rig.patches();
        expect(patches, hasLength(1), reason: 'exactly 1 PATCH');
        expect(
          _collapsed(patches.single),
          containsAll([
            ['Eat & drink', 'Pastéis de nata'],
            ['See', 'Miradouros'],
          ]),
        );
        expect(patches.single['content_md'], stored);
        expect(rig.ms().undoLabel, 'Fold “Pastéis de nata”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'exactly one undo step');
        expect(mapNode('2.0.0'), findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('Fold on the central node folds every main branch', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('c');

      await rig.tapFold();

      for (final key in ['0.0', '1.0', '2.0', '3.0', '4.0']) {
        expect(mapNode(key), findsNothing, reason: '$key hidden');
      }
      for (final key in ['0', '1', '2', '3', '4']) {
        expect(mapNode(key), findsOneWidget, reason: '$key shown');
      }
      await rig.fireDebounce();
      expect(rig.patches(), hasLength(1));
    }, variant: _ios);

    testWidgets(
      'on the central node Fold reads Unfold once every main branch is folded and Unfold shows them again',
      (tester) async {
        // #373 fills the edit slot by default, and a tap on the selected
        // central node would then rename it: keep the slot empty here
        // (TEST-CHANGE).
        final rig = await pumpMobileMap(
          tester,
          overrides: [mobileMapEditSlotProvider.overrideWithValue(null)],
        );
        final foldButton = find.byKey(const Key('mobile-map-sheet-fold'));
        // The central node stays selected through each Fold; selecting it
        // again before a read only taps it (the edit slot is empty).
        await rig.selectNode('c');
        expect(rig.textsUnder(foldButton), contains('Fold'));
        await rig.tapFold();
        await rig.selectNode('c');
        expect(
          rig.textsUnder(foldButton),
          contains('Unfold'),
          reason: 'every main branch is folded',
        );

        // One main branch opened again: the central node offers Fold.
        await rig.selectNode('2');
        expect(rig.textsUnder(foldButton), contains('Unfold'));
        await rig.tapFold();
        expect(mapNode('2.0'), findsOneWidget, reason: 'branch 2 reopened');
        await rig.selectNode('c');
        expect(
          rig.textsUnder(foldButton),
          contains('Fold'),
          reason: 'not every main branch is folded any more',
        );
        expect(rig.textsUnder(foldButton), isNot(contains('Unfold')));

        // Fold all again, then Unfold shows every branch's children.
        await rig.tapFold();
        expect(mapNode('2.0'), findsNothing);
        await rig.selectNode('c');
        expect(rig.textsUnder(foldButton), contains('Unfold'));
        await rig.tapFold();
        for (final key in ['0.0', '1.0', '2.0', '3.0', '4.0']) {
          expect(mapNode(key), findsOneWidget, reason: '$key shown again');
        }
        await rig.selectNode('c');
        expect(rig.textsUnder(foldButton), contains('Fold'));
        expect(rig.textsUnder(foldButton), isNot(contains('Unfold')));
      },
      variant: _ios,
    );
  });

  group('AC10 AC11 Fold on the central node keeps it selected', () {
    testWidgets(
      'on the central node Fold then Fold again keeps the sheet on central idea and sends no PATCH',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final foldButton = find.byKey(const Key('mobile-map-sheet-fold'));
        await rig.selectNode('c');
        expect(rig.ms().selection, isEmpty);
        expect(rig.textsUnder(rig.sheet), contains('central idea'));

        await rig.tapFold();

        expect(mapNode('2.0'), findsNothing, reason: 'every branch folded');
        expect(rig.ms().selection, isEmpty, reason: 'still the central node');
        expect(rig.textsUnder(rig.sheet), contains('central idea'));
        expect(rig.textsUnder(foldButton), contains('Unfold'));

        await rig.tapFold();

        expect(mapNode('2.0'), findsOneWidget, reason: 'every branch open');
        expect(mapNode('0.0'), findsOneWidget);
        expect(rig.ms().selection, isEmpty, reason: 'still the central node');
        expect(rig.textsUnder(rig.sheet), contains('central idea'));
        expect(rig.textsUnder(foldButton), contains('Fold'));
        expect(rig.textsUnder(foldButton), isNot(contains('Unfold')));

        await rig.fireDebounce();
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty, reason: '0 PATCH');
      },
      variant: _ios,
    );
  });

  group('AC11 a fold undone inside the debounce', () {
    testWidgets('Fold then Fold again before the debounce sends no PATCH', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('2.0');

      await rig.tapFold();
      expect(mapNode('2.0.0'), findsNothing);
      await rig.tapFold();
      expect(mapNode('2.0.0'), findsOneWidget, reason: 'unfolded again');

      await rig.fireDebounce();
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty, reason: '0 PATCH');
    }, variant: _ios);
  });

  group('AC20 a read-only note', () {
    testWidgets(
      'with the note read only Fold Child Sibling and the task box do nothing and send no PATCH',
      (tester) async {
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(
          tester,
          overrides: [
            ...log.overrides(),
            mobileEditorReadOnlyProvider.overrideWith(
              (ref, noteId) => noteId == mobileMapId,
            ),
          ],
        );
        final body = rig.editorState.contentMd;
        await rig.selectNode('2.0');
        expect(rig.ms().selection, [2, 0], reason: 'selecting still works');
        expect(rig.sheet.hitTestable(), findsOneWidget);

        // A tap on the selected node asks the edit slot, unless the note is
        // read only (the controller does not know the editor's read state).
        await tester.pump(const Duration(milliseconds: 400));
        await tapMapNode(tester, '2.0');
        expect(rig.ms().selection, [2, 0]);
        expect(log.edits, isEmpty, reason: 'no edit on a read only note');

        for (final key in [
          'mobile-map-sheet-fold',
          'mobile-map-sheet-child',
          'mobile-map-sheet-sibling',
        ]) {
          await tester.tap(find.byKey(Key(key)));
          await rig.settle();
        }
        expect(mapNode('2.0.0'), findsOneWidget, reason: 'not folded');
        expect(log.edits, isEmpty, reason: 'no add');

        await rig.actualSizeOn('1.1');
        final card = rig.rectOf('1.1');
        await tester.tapAt(Offset(card.left + 20.5, card.center.dy));
        await rig.settle();

        await rig.fireDebounce();
        expect(rig.editorState.contentMd, body);
        expect(rig.patches(), isEmpty, reason: '0 PATCH');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'with the note read only selecting pinching and panning still work',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          overrides: [
            mobileEditorReadOnlyProvider.overrideWith(
              (ref, noteId) => noteId == mobileMapId,
            ),
          ],
        );
        expect(rig.view, findsOneWidget, reason: 'the map host shows');
        final before = rig.viewport()!;
        final focal = rig.emptyPoint(min: 30, inset: 90);
        final a = await tester.startGesture(focal - const Offset(40, 0));
        final b = await tester.startGesture(focal + const Offset(40, 0));
        for (var i = 1; i <= 6; i++) {
          await a.moveTo(focal - Offset(40 + 5.0 * i, 0));
          await b.moveTo(focal + Offset(40 + 5.0 * i, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await a.up();
        await b.up();
        await rig.settle();
        expect(rig.viewport()!.zoom, greaterThan(before.zoom * 1.2));

        final zoomed = rig.viewport()!;
        await tester.timedDragFrom(
          rig.emptyPoint(min: 30),
          const Offset(50, 50),
          const Duration(milliseconds: 300),
        );
        await rig.settle();
        expect(rig.viewport()!.offset, isNot(zoomed.offset));

        await rig.selectNode('2');
        expect(rig.ms().selection, [2]);
      },
      variant: _ios,
    );
  });

  group('AC21 a server without mind maps', () {
    testWidgets(
      'on a server without mind_maps Fold shows Update memex to use mind maps and sends no PATCH',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          features: const ['canvas_edits'],
        );
        expect(rig.read(mindMapSupportProvider), isFalse);
        expect(rig.view, findsOneWidget, reason: 'the map still renders');
        expect(mapNode('2.0.0'), findsOneWidget);
        await rig.selectNode('2.0');

        await rig.tapFold();

        expect(find.byKey(const Key('mobile-write-error')), findsOneWidget);
        expect(find.text(kUpdateMemexForMindMaps), findsOneWidget);
        await rig.tapKey('mobile-write-error-ok');
        expect(find.text(kUpdateMemexForMindMaps), findsNothing);
        expect(mapNode('2.0.0'), findsOneWidget, reason: 'nothing folded');
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty, reason: '0 PATCH');

        // Every refused attempt shows it again (A4a).
        await rig.tapFold();
        expect(find.text(kUpdateMemexForMindMaps), findsOneWidget);
      },
      variant: _ios,
    );
  });
}
