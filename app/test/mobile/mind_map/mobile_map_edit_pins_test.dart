// WI #373 (C3, Spec #349 R14, R20-R22, R26, R37, R44, R47, R54, R62; boards
// P4, P6, D3-02): contracts of the phone edit layer and the new-map screen
// the AC tests above do not reach: the task key on a new empty node, the link
// key over a selection, the title chip's width and wrap, the central card
// growing with its typed title, a tap elsewhere ending the edit, Text view
// ending it, the accessory bar counting in for the tab bar, the bar on the
// home indicator, and the new map's Esc, lost focus and offline commit.
// Invented note text only.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_edit.dart'
    show MobileMapAccessoryBar;
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart'
    show mobileTabKey;
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A node other than [not] drawn clear of the accessory bar and the top
/// edge, to tap while a node is edited.
String _tappable(MobileMapRig rig, String not) {
  final barTop = rig.tester.getRect(rig.barKey('child')).top;
  final view = rig.viewRect;
  for (final path in [
    '3.0',
    '2.1',
    '1.1',
    '0.0',
    '4.0',
    '1.0',
    '3',
    '2',
    '1',
    '0',
    '4',
  ]) {
    if (path == not || mapNode(path).evaluate().isEmpty) continue;
    final c = rig.rectOf(path).center;
    if (c.dy < barTop - 20 && c.dy > view.top + 20 && c.dx > 20 && c.dx < 370) {
      return path;
    }
  }
  fail('no node is clear of the bar');
}

/// The most microtasks a tap-away may schedule before it counts as a
/// livelock (a normal one needs under a hundred).
const _microtaskBudget = 2000;

/// Runs [body] in a zone that throws once it has scheduled
/// [_microtaskBudget] microtasks, so a round that starts itself again for
/// ever fails the test at once instead of hanging the run. Returns how many
/// it scheduled.
Future<int> _countMicrotasks(Future<void> Function() body) async {
  var count = 0;
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      scheduleMicrotask: (self, parent, zone, task) {
        if (++count > _microtaskBudget) {
          throw StateError('over $_microtaskBudget microtasks: a livelock');
        }
        parent.scheduleMicrotask(zone, task);
      },
    ),
  );
  return count;
}

void main() {
  holdFontFetches();

  group('the accessory keys', () {
    testWidgets('the task key does nothing on a new node that is still empty', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('2.1');
      await rig.tapKey('mobile-map-sheet-child');
      expect(rig.editingKey, '2.1.0');
      final body = rig.editorState.contentMd;
      await rig.fireDebounce();
      final patches = rig.patches().length;

      await rig.tapBar('task');

      expect(rig.editingKey, '2.1.0', reason: 'still editing the new node');
      expect(rig.nodeAt('2.1.0'), isNotNull, reason: 'not removed');
      expect(rig.editorState.contentMd, body);
      await rig.fireDebounce();
      expect(rig.patches(), hasLength(patches), reason: 'nothing written');
    }, variant: _ios);

    testWidgets(
      'the task key on a new node with text makes it a task and goes on editing it',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');
        await rig.tapKey('mobile-map-sheet-child');
        await rig.type('Ask for the pastel');

        await rig.tapBar('task');

        expect(rig.editorState.contentMd, contains('[ ] Ask for the pastel'));
        expect(rig.editingKey, '2.1.0');
        expect(rig.fieldText, 'Ask for the pastel');
      },
      variant: _ios,
    );

    testWidgets('the link key replaces the selected text with two brackets', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');
      final editable = tester.widget<EditableText>(rig.editText);
      editable.controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await rig.settle();

      await rig.tapBar('link');

      expect(rig.fieldText, '[[ Tower', reason: 'Belém replaced');
      expect(rig.fieldSelection, const TextSelection.collapsed(offset: 2));
      expect(rig.linkPanel.hitTestable(), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'the link key at the end of the text types the brackets there',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');

        await rig.tapBar('link');

        expect(rig.fieldText, 'Belém Tower[[');
        expect(rig.fieldSelection, const TextSelection.collapsed(offset: 13));
      },
      variant: _ios,
    );

    testWidgets('Child on a node with text keeps the text and adds its child', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');
      await rig.type('Belém Tower at dusk');

      await rig.tapBar('child');

      expect(rig.textOf('3.1'), 'Belém Tower at dusk');
      expect(rig.editingKey, '3.1.0');
      expect(rig.fieldText, isEmpty);
    }, variant: _ios);
  });

  group('the edited card and the bar', () {
    testWidgets(
      'the edited central card grows with the typed title and stays centred',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        final before = tester.getRect(rig.editField);

        await rig.type('A much longer title for the Lisbon trip map');

        final after = tester.getRect(rig.editField);
        expect(after.width, greaterThan(before.width + 20), reason: 'grew');
        expect(after.center.dx, closeTo(before.center.dx, 0.5));
        expect(after.height, closeTo(before.height, 0.5));

        await rig.type('x');

        final short = tester.getRect(rig.editField);
        expect(
          short.width,
          closeTo(before.width, 0.5),
          reason: 'never smaller',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the accessory bar counts in for the tab bar while a node is edited',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('3.1');
        int up() => rig.container.read(mobileMapSheetsUpProvider);
        expect(up(), 1, reason: 'the selection sheet');

        await tapMapNode(tester, '3.1');

        expect(rig.editField, findsOneWidget);
        expect(rig.sheet.hitTestable(), findsNothing, reason: 'sheet hidden');
        expect(up(), 1, reason: 'the bar stands in for the sheet');
        expect(
          find.byKey(mobileTabKey(MobileTab.maps)).hitTestable(),
          findsNothing,
          reason: 'no tab bar while editing',
        );

        await rig.tapBar('done');

        expect(up(), 1, reason: 'the bar left, the sheet is back');
      },
      variant: _ios,
    );

    testWidgets(
      'without a keyboard the accessory bar sits on the home indicator area',
      (tester) async {
        tester.view.padding = const FakeViewPadding(top: 54, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 54, bottom: 34);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');

        final bar = tester.getRect(rig.barKey('child'));
        expect(bar.bottom, lessThanOrEqualTo(844 - 34 + 0.5));
        expect(bar.bottom, greaterThan(844 - 34 - 44), reason: 'right on it');
        // The bar itself, not its Done key: the test font is wider than the
        // board's, so the row scales down to fit and its keys sit inside.
        final whole = tester.getRect(find.byType(MobileMapAccessoryBar));
        expect(whole.bottom, closeTo(844 - 34, 0.5));
        expect(whole.height, closeTo(44, 0.5));
      },
      variant: _ios,
    );

    testWidgets('Text view ends the edit of a node and keeps its text', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');
      await rig.type('Belém Tower at dusk');

      await rig.tapKey('mobile-map-mode-text');

      expect(rig.ms().editing, isNull);
      expect(rig.textOf('3.1'), 'Belém Tower at dusk');
      expect(rig.editField, findsNothing);
    }, variant: _ios);

    testWidgets(
      'Text view ends a central title edit and drops the typed title',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.type('Lisbon trip');

        await rig.tapKey('mobile-map-mode-text');

        expect(rig.ms().editing, isNull);
        expect(rig.textOf('c'), lisbonTitle);
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty, reason: 'nothing renamed');
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );
  });

  group('a tap elsewhere ends the edit', () {
    testWidgets(
      'a tap on another node ends it with the text kept and selects that node',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        await rig.type('Belém Tower at dusk');

        final other = _tappable(rig, '3.1');

        await tapMapNode(tester, other);

        expect(rig.editField, findsNothing);
        expect(rig.textOf('3.1'), 'Belém Tower at dusk');
        expect(rig.selectedKey, other);
      },
      variant: _ios,
    );

    testWidgets('a tap on the canvas ends it and selects nothing', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');
      await rig.type('Belém Tower at dusk');
      final area = rig.visibleMapRect;

      await tester.tapAt(area.topLeft + const Offset(6, 6));
      await rig.settle();

      expect(rig.editField, findsNothing);
      expect(rig.textOf('3.1'), 'Belém Tower at dusk');
      expect(rig.selectedKey, isNull);
    }, variant: _ios);

    testWidgets(
      'a tap on the canvas while a central title is typed renames the note and selects nothing',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type('Lisbon trip');

        await tester.tapAt(rig.visibleMapRect.topLeft + const Offset(6, 6));
        await rig.settle();

        expect(rig.editField, findsNothing);
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
        expect(rig.textOf('c'), 'Lisbon trip');
        expect(rig.selectedKey, isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on the canvas while a refused central title is typed keeps the title edited and selected',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type(mobileMapPackingTitle);

        // A tap-away that thought the refused title had ended would start
        // another round at once, for ever: count the microtasks, not time.
        final microtasks = await _countMicrotasks(() async {
          await tester.tapAt(rig.visibleMapRect.topLeft + const Offset(6, 6));
          await rig.settle();
        });
        expect(microtasks, lessThan(_microtaskBudget));

        expect(rig.titleError, findsOneWidget, reason: 'the refusal shows');
        expect(
          rig.shows(wi373Taken(mobileMapPackingTitle), under: rig.titleError),
          isTrue,
        );
        expect(rig.editField, findsOneWidget, reason: 'still in edit mode');
        expect(rig.editingKey, 'c');
        expect(rig.fieldText, mobileMapPackingTitle);
        expect(rig.selectedKey, 'c', reason: 'the central node stays selected');
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );
  });

  group('the title chip', () {
    testWidgets(
      'a long server message wraps at the chip width 32 less than the screen',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type('a|b');

        await rig.tapBar('done');

        final chip = tester.getRect(rig.titleError);
        expect(chip.width, closeTo(358, 0.5), reason: 'the widest it grows');
        expect(chip.left, greaterThanOrEqualTo(0), reason: 'on screen');
        expect(chip.right, lessThanOrEqualTo(390), reason: 'on screen');
        expect(chip.height, greaterThan(40), reason: 'two lines');
      },
      variant: _ios,
    );
  });

  group('the new map screen', () {
    Future<MobileMapRig> openNewMap(WidgetTester tester) async {
      final rig = await pumpMobileMap(
        tester,
        title: wi373OtherMapTitle,
        open: false,
      );
      Wi373Server(rig);
      await rig.newMapFromMaps();
      expect(rig.newHint, findsOneWidget);
      return rig;
    }

    testWidgets(
      'Esc with nothing refused keeps the screen and the typed title',
      (tester) async {
        final rig = await openNewMap(tester);
        await rig.type('Trip to Lisbon');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rig.settle();

        expect(rig.newHint, findsOneWidget, reason: 'still the new map');
        expect(rig.fieldText, 'Trip to Lisbon');
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets('Esc after a refused first title discards the new map', (
      tester,
    ) async {
      final rig = await openNewMap(tester);
      final stored = rig.notes.notes.length;
      await rig.type(mobileMapPackingTitle);
      await rig.pressReturn();
      expect(rig.titleError, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await rig.settle();

      expect(rig.newHint, findsNothing);
      expect(rig.editField, findsNothing);
      expect(rig.titleError, findsNothing);
      expect(rig.byKey('mobile-maps-sort').hitTestable(), findsOneWidget);
      expect(rig.notes.notes, hasLength(stored));
    }, variant: _ios);

    testWidgets(
      'a tap on the canvas keeps the typed title and creates nothing',
      (tester) async {
        final rig = await openNewMap(tester);
        await rig.type('Trip to Lisbon');

        await tester.tapAt(rig.visibleMapRect.topLeft + const Offset(6, 6));
        await rig.settle();

        expect(rig.newHint, findsOneWidget);
        expect(rig.editField, findsOneWidget, reason: 'the title edit goes on');
        expect(rig.fieldText, 'Trip to Lisbon');
        await rig.fireDebounce();
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'Return on an empty title creates nothing and goes on editing',
      (tester) async {
        final rig = await openNewMap(tester);

        await rig.pressReturn();

        expect(rig.editField, findsOneWidget);
        expect(rig.newHint, findsOneWidget);
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets('Return on a title of only spaces creates nothing', (
      tester,
    ) async {
      final rig = await openNewMap(tester);
      await rig.type('   ');

      await rig.pressReturn();

      expect(rig.editField, findsOneWidget);
      expect(rig.posts, isEmpty);
    }, variant: _ios);

    testWidgets('the title is trimmed when the map is created', (tester) async {
      final rig = await openNewMap(tester);
      await rig.type('  Trip to Lisbon  ');

      await rig.pressReturn();
      await rig.fireDebounce();

      expect(rig.posts, hasLength(1));
      expect(rig.posts.single['title'], 'Trip to Lisbon');
    }, variant: _ios);

    testWidgets(
      'with the server unreachable a title commits nothing and shows the connection hint inline',
      (tester) async {
        final rig = await openNewMap(tester);
        await rig.type('Trip to Lisbon');
        await rig.goOffline();

        await rig.pressReturn();

        expect(rig.posts, isEmpty);
        expect(rig.editField, findsOneWidget, reason: 'back in edit mode');
        expect(rig.fieldText, 'Trip to Lisbon');
        expect(
          rig.shows('Needs a connection to nas', under: rig.titleError),
          isTrue,
        );
        expect(rig.newHint, findsNothing, reason: 'the chip, not the hint');
      },
      variant: _ios,
    );
  });
}
