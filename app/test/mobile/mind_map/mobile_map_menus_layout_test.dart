// WI #374 (C4, Spec #349 R46, R49; review r1 F4): the phone node menu, Move…
// sheet, map menu and undo snackbar fit a phone held sideways and a large
// text size. They scroll inside the screen (every row reachable, no
// overflow), and their rows, headers and the snackbar grow with the text
// scale; at the standard size the board's rects hold (the golden tests).
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`).
// Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// An iPhone on its side.
const _landscape = Size(844, 390);

/// Turns the pumped window on its side, as the user rotating the phone.
Future<void> _rotate(WidgetTester tester, MobileMapRig rig) async {
  tester.view.physicalSize = _landscape;
  addTearDown(tester.view.resetPhysicalSize);
  await rig.settle();
}

/// The text scale of the whole app, set after the pump.
Future<void> _scale(WidgetTester tester, MobileMapRig rig, double scale) async {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await rig.settle();
}

/// Scrolls the menu's row [key] into the screen and returns its rect.
Future<Rect> _reach(WidgetTester tester, MobileMapRig rig, String key) async {
  final row = find.byKey(Key(key));
  expect(row, findsOneWidget, reason: '$key is built');
  await tester.ensureVisible(row);
  await rig.settle();
  final rect = tester.getRect(row);
  final screen = Offset.zero & tester.view.physicalSize;
  expect(
    screen.contains(rect.center),
    isTrue,
    reason: '$key is reachable inside the screen: $rect',
  );
  return rect;
}

void main() {
  holdFontFetches();

  group('AC1 menus on a phone held sideways', () {
    testWidgets(
      'on a phone held sideways the node menu scrolls to Delete without overflow',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _rotate(tester, rig);
        await wi374OpenNodeMenu(rig, '3.0');
        expect(
          tester.takeException(),
          isNull,
          reason: 'no RenderFlex overflow',
        );

        final menu = tester.getRect(find.byKey(const Key(wi374NodeMenu)));
        expect(
          menu.bottom,
          lessThanOrEqualTo(_landscape.height),
          reason: 'the menu stays inside the screen: $menu',
        );
        await _reach(tester, rig, 'mobile-map-node-delete');
        await tester.tap(find.byKey(const Key('mobile-map-node-delete')));
        await rig.settle();
        expect(rig.ms().undoLabel, 'Delete “Tram 28”');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'on a phone held sideways the Move sheet scrolls to Switch side without overflow',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _rotate(tester, rig);
        await wi374OpenMove(rig, '2.0');
        expect(tester.takeException(), isNull);
        final sheet = find.byKey(const Key('mobile-map-move-sheet'));
        if (sheet.evaluate().isNotEmpty) {
          expect(
            tester.getRect(sheet).bottom,
            lessThanOrEqualTo(_landscape.height),
          );
        }
        await _reach(tester, rig, 'mobile-map-move-side');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'on a phone held sideways the map menu scrolls to Delete without overflow',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _rotate(tester, rig);
        await wi374OpenMapMenu(rig);
        expect(
          tester.takeException(),
          isNull,
          reason: 'no RenderFlex overflow',
        );

        await _reach(tester, rig, 'mobile-map-menu-delete');
        await tester.tap(find.byKey(const Key('mobile-map-menu-delete')));
        await rig.settle();
        expect(find.text('Delete Trip to Lisbon?'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC1 a node name that fills the header line', () {
    testWidgets(
      'a node whose name fills the header line opens the node menu without overflow',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          body:
              '- Where to stay\n'
              '  - A name long enough to fill the whole header line of the menu\n'
              '  - Hotel\n',
        );
        await wi374OpenNodeMenu(rig, '0.0');
        expect(
          tester.takeException(),
          isNull,
          reason: 'the name leaves the detail no room: no overflow',
        );
        final header = wi374Texts(rig, wi374NodeMenu);
        expect(header.first, startsWith('A name long enough'));
      },
      variant: _ios,
    );

    testWidgets(
      'a long node name in the node menu header keeps the gap before the in parent text',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          body:
              '- Where to stay\n'
              '  - A name long enough to fill the whole header line of the menu\n'
              '  - Hotel\n',
        );
        await wi374OpenNodeMenu(rig, '0.0');
        final name = tester.getRect(
          find.descendant(
            of: find.byKey(const Key(wi374NodeMenu)),
            matching: find.textContaining('A name long enough'),
          ),
        );
        final detail = tester.getRect(
          find.descendant(
            of: find.byKey(const Key(wi374NodeMenu)),
            matching: find.text('in Where to stay'),
          ),
        );
        expect(
          name.right,
          lessThanOrEqualTo(detail.left - 10 + 0.01),
          reason: 'the name never takes the 10 px gap before the detail',
        );
        expect(name.width, greaterThan(100), reason: 'the name keeps room');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC1 menus at a large text size', () {
    testWidgets(
      'at twice the text size the node menu rows grow taller than 48 and nothing overflows',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await rig.selectNode('3.0');
        await _scale(tester, rig, 2);
        await wi374ReopenNodeMenu(rig);
        expect(
          tester.takeException(),
          isNull,
          reason: 'no RenderFlex overflow',
        );
        final row = tester.getRect(
          find.byKey(const Key('mobile-map-node-move')),
        );
        expect(row.height, greaterThan(48), reason: 'the row grows: $row');
        await _reach(tester, rig, 'mobile-map-node-delete');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'at twice the text size the map menu rows grow taller than 46 and nothing overflows',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _scale(tester, rig, 2);
        await wi374OpenMapMenu(rig);
        expect(
          tester.takeException(),
          isNull,
          reason: 'no RenderFlex overflow',
        );
        final row = tester.getRect(
          find.byKey(const Key('mobile-map-menu-undo')),
        );
        expect(row.height, greaterThan(46), reason: 'the row grows: $row');
        await _reach(tester, rig, 'mobile-map-menu-delete');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'at twice the text size the Move sheet rows grow and nothing overflows',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await rig.selectNode('3.0');
        await _scale(tester, rig, 2);
        await wi374ReopenNodeMenu(rig);
        await rig.tapKey('mobile-map-node-move');
        expect(
          tester.takeException(),
          isNull,
          reason: 'no RenderFlex overflow',
        );
        final row = tester.getRect(find.byKey(const Key('mobile-map-move-up')));
        expect(row.height, greaterThan(48), reason: 'the row grows: $row');
        await _reach(tester, rig, 'mobile-map-move-side');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'at twice the text size the snackbar is taller than 48 and its Undo wider than 76',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _scale(tester, rig, 2);
        await wi374OpenNodeMenu(rig, '3.0');
        await rig.tapKey('mobile-map-node-delete');
        expect(rig.byKey(wi374Snackbar), findsOneWidget);
        final bar = tester.getRect(find.byKey(const Key(wi374Snackbar)));
        final undo = tester.getRect(find.byKey(const Key(wi374SnackbarUndo)));
        expect(bar.height, greaterThan(48), reason: 'the bar grows: $bar');
        expect(undo.width, greaterThan(76), reason: 'the Undo grows: $undo');
        expect(
          undo.right,
          closeTo(bar.right, 0.5),
          reason: 'at the right edge',
        );
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
      variant: _ios,
    );

    testWidgets(
      'at the standard text size the snackbar is 366 by 48 with a 76 wide Undo',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await wi374OpenNodeMenu(rig, '3.0');
        await rig.tapKey('mobile-map-node-delete');
        final bar = tester.getRect(find.byKey(const Key(wi374Snackbar)));
        final undo = tester.getRect(find.byKey(const Key(wi374SnackbarUndo)));
        expect(bar.width, closeTo(366, 0.5));
        expect(bar.height, closeTo(48, 0.5));
        expect(undo.width, closeTo(76, 0.5));
        expect(undo.height, closeTo(48, 0.5));
      },
      variant: _ios,
    );
  });
}
