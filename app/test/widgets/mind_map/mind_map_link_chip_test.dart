// WI #362 (A8, Spec #349 R45, D14; board D3-10, pack 362): the linked-note
// chip A3 paints in a card holding a wikilink gets a press target
// (`mind-map-link-chip-<key>`). It takes the press (no select, no drag); a
// click follows the node's first link, resolved through the editor's title
// lookup, in the same tab (one Tab history entry) and a ⌘-click opens it in
// a new tab, both through `tabsProvider.notifier.follow`. Hovering it 400 ms
// shows the tooltip (252 x 53.88, 14 px under the card, left-aligned,
// clamped 8 px inside the map area): `Open “<title>”` `click`, `In a new
// tab` `⌘-click`. After a same-tab open the note's toolbar shows the back
// chip `← <map title>` (`mind-map-back-chip`), which is Tab history Back
// with the map's viewport kept; it clears at the next arrival anywhere
// else. A link to a title with no note does nothing. Board D1's map holds
// `[[Lisbon stays]]` at 1.0. Seams: `wi362_links_rig.dart`.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_links.dart';
import 'package:open_memex_app/src/widgets/mind_map/map_back_chip.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/recording_tabs.dart';
import '../../support/wi362_links_rig.dart';

const _stays = NoteTab(wi362LisbonStaysId);
const _mapTab = NoteTab(mindMapPumpId);

const _twoLinks =
    '- Where to stay\n'
    '  - [[Lisbon stays]] or [[Casa Alfama]]\n'
    '  - [[Nowhere cafe]]\n'
    '  - Book by Friday\n';

/// Shows the map at 100% with node [key] in the middle of the map area.
Future<void> _centre(MindMapHarness h, String key) async {
  await h.actualSize();
  await h.panSoThat(h.rectOf(key).center, h.canvasRect.center);
}

/// A mouse hovering at an empty point of the map, moved onto [target].
Future<TestGesture> _hover(MindMapHarness h, Finder target) async {
  final mouse = await h.hoverMouse(h.emptyPoint());
  await mouse.moveTo(h.tester.getCenter(target));
  await h.tester.pump();
  return mouse;
}

void main() {
  holdFontFetches();

  group('AC7 the chip and its tooltip (R45, D3-10)', () {
    testWidgets(
      'a node holding Lisbon stays shows the link chip and hovering it shows the open and new tab hints',
      (tester) async {
        final h = await wi362Pump(tester);
        expect(h.textOf('1.0'), '[[Lisbon stays]]');
        expect(h.linkChip('1.0'), findsOneWidget);
        expect(h.linkChip('0.1'), findsNothing, reason: 'no link, no chip');
        expect(h.linkChip('1'), findsNothing);
        await _centre(h, '1.0');

        final mouse = await _hover(h, h.linkChip('1.0'));
        await h.wait(const Duration(milliseconds: 300));
        expect(h.linkTooltip, findsNothing, reason: 'not before 400 ms');
        await h.wait(const Duration(milliseconds: 150));
        await h.settle();

        expect(h.linkTooltip, findsOneWidget);
        final text = h.textUnder(h.linkTooltip);
        expect(text, contains('Open“Lisbonstays”'));
        expect(text, contains('click'));
        expect(text, contains('Inanewtab'));
        expect(text, contains('⌘-click'));
        expect(
          text.indexOf('Open“Lisbonstays”'),
          lessThan(text.indexOf('Inanewtab')),
          reason: 'open first, new tab second',
        );

        // Leaving the chip hides it.
        await mouse.moveTo(h.emptyPoint());
        await h.wait(const Duration(milliseconds: 500));
        await h.settle();
        expect(h.linkTooltip, findsNothing);
        expect(h.selectedKey, isNull, reason: 'hovering selects nothing');
      },
    );

    testWidgets(
      'the tooltip card is 252 by 53.88 and sits 14 px under the card left-aligned to it',
      (tester) async {
        final h = await wi362Pump(tester);
        await _centre(h, '1.0');
        final card = h.rectOf('1.0');

        await _hover(h, h.linkChip('1.0'));
        await h.wait(const Duration(milliseconds: 450));
        await h.settle();

        final tip = tester.getRect(h.linkTooltip);
        expect(tip.width, closeTo(252, 1));
        expect(tip.height, closeTo(53.88, 1));
        expect(tip.left, closeTo(card.left, 1));
        expect(tip.top, closeTo(card.bottom + 14, 2.5));
      },
    );

    testWidgets(
      'near the map area right edge the tooltip is kept 8 px inside it',
      (tester) async {
        final h = await wi362Pump(tester);
        await h.actualSize();
        final area = h.canvasRect;
        final target = Offset(area.right - 90, area.center.dy);
        await h.panSoThat(h.rectOf('1.0').centerLeft, target);
        expect(h.rectOf('1.0').left, closeTo(area.right - 90, 1));

        await _hover(h, h.linkChip('1.0'));
        await h.wait(const Duration(milliseconds: 450));
        await h.settle();

        final tip = tester.getRect(h.linkTooltip);
        expect(tip.right, closeTo(area.right - 8, 1));
        expect(tip.left, lessThan(h.rectOf('1.0').left));
      },
    );

    testWidgets(
      'the chip press target covers the painted chip and a press beside it selects the node',
      (tester) async {
        final tabs = TabsRecorder();
        final h = await wi362Pump(tester, tabs: tabs);
        await _centre(h, '1.0');
        final card = h.rectOf('1.0');
        final chip = tester.getRect(h.linkChip('1.0'));

        // Pack 362: chip at (13, 5.5), 21 high; card = 13 + chip + 27.
        expect(chip.left, closeTo(card.left + 13, 1));
        expect(chip.height, closeTo(21, 0.5));
        expect(chip.center.dy, closeTo(card.center.dy, 0.5));
        expect(chip.right, closeTo(card.right - 27, 1));

        // At 200% it scales with the card.
        h.viewportApi.set(MindMapViewport(offset: h.viewport!.offset, zoom: 2));
        await h.settle();
        final card2 = h.rectOf('1.0');
        final chip2 = tester.getRect(h.linkChip('1.0'));
        expect(chip2.left, closeTo(card2.left + 26, 1.5));
        expect(chip2.height, closeTo(42, 1));
        expect(chip2.right, closeTo(card2.right - 54, 1.5));

        // The card body beside the chip still selects (D14).
        await tester.tapAt(
          Offset(card2.left + 8, card2.center.dy),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        expect(h.selectedKey, '1.0');
        expect(tabs.followed, isEmpty);
        expect(h.tabState.activeTab, _mapTab);
      },
    );
  });

  group('AC8 AC9 opening the note (R45, D14)', () {
    testWidgets(
      'clicking the link chip shows Lisbon stays in the same tab without selecting the node',
      (tester) async {
        final tabs = TabsRecorder();
        final h = await wi362Pump(tester, tabs: tabs);
        await h.select('0.1');
        final open = h.tabState.tabs.length;
        expect(h.tabState.canGoBack, isFalse);

        await tester.tap(h.linkChip('1.0'), kind: PointerDeviceKind.mouse);
        expect(h.selectedKey, '0.1', reason: 'the chip took the press');
        expect(h.ms.editing, isNull);
        await h.settle();

        expect(tabs.followed, [_stays]);
        expect(h.tabState.tabs.length, open, reason: 'the same tab');
        expect(h.tabState.activeTab, _stays);
        expect(h.tabState.activeNoteId, wi362LisbonStaysId);
        expect(h.tabState.canGoBack, isTrue, reason: 'one history entry');
        expect(h.view, findsNothing, reason: 'the note shows, not the map');
        expect(h.updates, isEmpty, reason: 'the map was not written');
        final back = h.read(mindMapBackLinkProvider);
        expect(back?.mapId, mindMapPumpId);
        expect(back?.noteId, wi362LisbonStaysId);

        // One entry: Back is the map.
        h.tabs.back();
        await h.settle();
        expect(h.tabState.activeTab, _mapTab);
        expect(h.tabState.canGoBack, isFalse);
      },
    );

    testWidgets('dragging from the link chip opens nothing and moves nothing', (
      tester,
    ) async {
      final tabs = TabsRecorder();
      final h = await wi362Pump(tester, tabs: tabs);
      await h.select('0.1');
      final body = h.body;
      final from = tester.getCenter(h.linkChip('1.0'));

      final drag = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 1; i <= 6; i++) {
        await drag.moveTo(from + Offset(12.0 * i, 9.0 * i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await h.settle();

      expect(tabs.followed, isEmpty, reason: 'a drag is not a click');
      expect(h.tabState.activeTab, _mapTab);
      expect(h.selectedKey, '0.1');
      expect(h.body, body);
      expect(h.textOf('1.0'), '[[Lisbon stays]]');
      expect(h.ms.canUndo, isFalse);
    });

    testWidgets(
      'Command clicking the link chip opens Lisbon stays in a new tab and keeps the map tab',
      (tester) async {
        final tabs = TabsRecorder();
        final h = await wi362Pump(tester, tabs: tabs);
        final open = h.tabState.tabs.length;

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(h.linkChip('1.0'), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await h.settle();

        expect(tabs.followed, [_stays]);
        expect(h.tabState.tabs.length, open + 1);
        expect(h.tabState.tabs, contains(_mapTab));
        expect(h.tabState.tabs, contains(_stays));
        expect(
          h.read(mindMapBackLinkProvider),
          isNull,
          reason: 'no back chip for a new tab',
        );
        expect(h.selectedKey, isNull, reason: 'the chip took the press');
      },
    );
  });

  group('AC10 the back chip (R45)', () {
    testWidgets(
      'after a same-tab open the toolbar back chip returns to the map with its viewport and a sidebar open shows no chip',
      (tester) async {
        final h = await wi362Pump(tester);
        await _centre(h, '1.0');
        h.viewportApi.set(
          MindMapViewport(
            offset: h.viewport!.offset + const Offset(37, -21),
            zoom: 1.25,
          ),
        );
        await h.settle();
        final kept = h.viewport!;
        expect(kept.zoom, 1.25);

        await h.click(h.linkChip('1.0'));
        expect(h.tabState.activeTab, _stays);

        final toolbar = h.byKey('editor-toolbar');
        expect(
          find.descendant(of: toolbar, matching: h.backChip),
          findsOneWidget,
        );
        expect(h.textUnder(h.backChip), '←TriptoLisbon');

        await h.click(h.backChip);

        expect(h.tabState.activeTab, _mapTab);
        expect(h.tabState.canGoBack, isFalse, reason: 'it was Back');
        expect(h.view, findsOneWidget);
        expect(h.viewport!.zoom, closeTo(kept.zoom, 1e-9));
        expect(h.viewport!.offset.dx, closeTo(kept.offset.dx, 0.01));
        expect(h.viewport!.offset.dy, closeTo(kept.offset.dy, 0.01));
        expect(h.backChip, findsNothing);

        // The sidebar's click goes through follow: no chip on that open.
        h.tabs.follow(_stays);
        await h.settle();
        expect(h.tabState.activeNoteId, wi362LisbonStaysId);
        expect(h.byKey('editor-toolbar'), findsOneWidget);
        expect(h.backChip, findsNothing);
      },
    );

    testWidgets('the back chip clears at the next arrival anywhere else', (
      tester,
    ) async {
      final h = await wi362Pump(tester);
      await h.click(h.linkChip('1.0'));
      expect(h.backChip, findsOneWidget);

      h.tabs.follow(const NoteTab(wi362CasaId));
      await h.settle();
      expect(h.tabState.activeNoteId, wi362CasaId);
      expect(h.backChip, findsNothing);

      // Back onto the note: the chip stays cleared.
      h.tabs.back();
      await h.settle();
      expect(h.tabState.activeNoteId, wi362LisbonStaysId);
      expect(h.byKey('editor-toolbar'), findsOneWidget);
      expect(h.backChip, findsNothing);
      expect(h.read(mindMapBackLinkProvider), isNull);
    });
  });

  group('AC10 the back chip guards (R45)', () {
    testWidgets(
      'a switch to another tab already showing the note clears the back chip',
      (tester) async {
        final h = await wi362Pump(tester);
        // Lisbon stays is open in tab 1 before the map's chip opens it.
        await h.openTab(_stays);
        expect(h.tabState.activeIndex, 1);
        h.tabs.setActive(0);
        await h.settle();
        expect(h.tabState.activeTab, _mapTab);

        await h.click(h.linkChip('1.0'));
        expect(h.tabState.activeIndex, 0);
        expect(h.tabState.activeTab, _stays, reason: 'the map tab shows it');
        expect(h.read(mindMapBackLinkProvider)?.noteId, wi362LisbonStaysId);
        expect(h.backChip, findsOneWidget);

        // Tab 1 shows the same note, but not from the map: no chip there.
        h.tabs.setActive(1);
        await h.settle();
        expect(h.tabState.activeNoteId, wi362LisbonStaysId);
        expect(h.byKey('editor-toolbar'), findsOneWidget);
        expect(h.backChip, findsNothing);
        expect(h.read(mindMapBackLinkProvider), isNull);
      },
    );

    testWidgets('a link to the map itself shows no back chip', (tester) async {
      final tabs = TabsRecorder();
      final h = await wi362Pump(
        tester,
        body: '- Where to stay\n  - [[$lisbonTitle]]\n',
        tabs: tabs,
      );
      expect(h.linkChip('0.0'), findsOneWidget);

      await h.click(h.linkChip('0.0'));

      expect(tabs.followed, [_mapTab], reason: 'the title resolves to the map');
      expect(h.tabState.activeTab, _mapTab);
      expect(h.view, findsOneWidget);
      expect(h.read(mindMapBackLinkProvider), isNull);
    });

    testWidgets(
      'a Command click that evicts a tab at the tab cap shows no back chip',
      (tester) async {
        final h = await wi362Pump(
          tester,
          restore: [
            for (var i = 1; i < kMaxOpenTabs; i++)
              NoteTab(
                '01J9FILLER00000000000000${i.toString().padLeft(3, '0')}',
              ),
          ],
        );
        expect(h.tabState.tabs.length, kMaxOpenTabs);
        expect(h.tabState.activeIndex, kMaxOpenTabs - 1);
        expect(h.tabState.activeTab, _mapTab);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(h.linkChip('1.0'), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await h.settle();

        // The new tab took the last place and the oldest tab went: the
        // active index and the tab count are as before, the tabs are not.
        expect(h.tabState.tabs.length, kMaxOpenTabs);
        expect(h.tabState.activeIndex, kMaxOpenTabs - 1);
        expect(h.tabState.activeTab, _stays);
        expect(h.tabState.tabs, contains(_mapTab));
        expect(h.read(mindMapBackLinkProvider), isNull);
        expect(h.backChip, findsNothing);
      },
    );

    testWidgets('a short map title keeps the back chip hugging its text', (
      tester,
    ) async {
      final h = await wi362Pump(tester);

      await h.click(h.linkChip('1.0'));

      expect(h.textUnder(h.backChip), '←TriptoLisbon');
      final box = tester.getRect(h.backChip);
      final text = tester.getRect(
        find.descendant(
          of: h.backChip,
          matching: find.text('← Trip to Lisbon'),
        ),
      );
      // 8 px padding and a 1 px border on each side of the text, no more.
      expect(box.width, lessThan(kMapBackChipMaxWidth - 40));
      expect(box.width - text.width, closeTo(18, 2.5));
    });

    testWidgets(
      'a long map title keeps the back chip at most 200 px wide and a button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final title = 'A long trip title ${'about the whole of Portugal ' * 6}';
        final h = await wi362Pump(tester, title: title);

        await h.click(h.linkChip('1.0'));

        expect(h.backChip, findsOneWidget);
        final box = tester.getRect(h.backChip);
        expect(box.width, lessThanOrEqualTo(kMapBackChipMaxWidth + 0.01));
        expect(box.width, closeTo(kMapBackChipMaxWidth, 0.5), reason: 'capped');
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(
          find.descendant(
            of: h.byKey('editor-toolbar'),
            matching: find.text('← $title'),
          ),
          findsOneWidget,
          reason: 'the whole title is the text, drawn ellipsized',
        );
        expect(
          tester
              .getSemantics(h.backChip)
              .getSemanticsData()
              .flagsCollection
              .isButton,
          isTrue,
        );
        semantics.dispose();
      },
    );
  });

  group('AC11 several links and a missing note', () {
    testWidgets('a node with two links opens the first', (tester) async {
      final tabs = TabsRecorder();
      final h = await wi362Pump(tester, body: _twoLinks, tabs: tabs);
      expect(h.ms.doc.nodes.first.children.first.links, [
        'Lisbon stays',
        'Casa Alfama',
      ]);

      await h.click(h.linkChip('0.0'));

      expect(tabs.followed, [_stays]);
      expect(h.tabState.activeNoteId, wi362LisbonStaysId);
    });

    testWidgets('a link to a title with no note does nothing', (tester) async {
      final tabs = TabsRecorder();
      final h = await wi362Pump(tester, body: _twoLinks, tabs: tabs);
      await h.select('0.2');
      final open = h.tabState.tabs.length;
      expect(h.linkChip('0.1'), findsOneWidget);

      await h.click(h.linkChip('0.1'));

      expect(tabs.followed, isEmpty);
      expect(tabs.navigated, isEmpty);
      expect(h.tabState.tabs.length, open);
      expect(h.tabState.activeTab, _mapTab);
      expect(h.view, findsOneWidget);
      expect(h.selectedKey, '0.2', reason: 'the chip still took the press');
      expect(h.read(mindMapBackLinkProvider), isNull);
    });

    testWidgets(
      'a click on the chip counts toward no double-click on its card',
      (tester) async {
        final tabs = TabsRecorder();
        final h = await wi362Pump(tester, body: _twoLinks, tabs: tabs);
        await _centre(h, '0.1');
        final card = h.rectOf('0.1');
        final chip = tester.getRect(h.linkChip('0.1'));
        final beside = Offset(card.left + 3, card.center.dy);
        expect(chip.left, greaterThan(beside.dx + 3));

        // Body, then chip: the second press is the chip's.
        await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(h.linkChip('0.1'), kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.ms.editing, isNull, reason: 'body then chip');
        expect(h.editField, findsNothing);

        // Chip, then body: the chip armed nothing.
        await h.wait(const Duration(seconds: 1));
        await tester.tap(h.linkChip('0.1'), kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.ms.editing, isNull, reason: 'chip then body');
        expect(h.editField, findsNothing);
        expect(tabs.followed, isEmpty);
      },
    );
  });
}
