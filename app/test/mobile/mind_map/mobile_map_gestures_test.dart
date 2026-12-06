// WI #372 (C2, Spec #349 R43, R45, R47, R61; TD9; rulings D14, D17): touch on
// the phone map. A tap selects the nearest card within 22 pt at once (no
// double-tap wait) and a tap on empty space clears; a tap on the selected
// node asks the edit slot; a pinch zooms about its focal point and a drag on
// empty space pans, neither laying out again nor sending anything; the
// viewport lives for the session and the first open fits at most 100%; the
// task box and the link chip take their own press.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_view.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Leaf nodes of the Lisbon map tried, in order, for an empty spot beside
/// a card's right edge.
const _rightEdgeCandidates = ['2.1', '0.1', '1.1', '3.1', '4.1', '2.0.1'];

/// The rects of every card shown.
Map<String, Rect> _cards(MobileMapRig rig) => {
  for (final k in rig.nodeKeys) k: rig.rectOf(k),
};

/// The nearest card to [p] other than [except], and its distance.
(String, double) _nearestOther(MobileMapRig rig, Offset p, String except) {
  var best = ('', double.infinity);
  for (final MapEntry(:key, :value) in _cards(rig).entries) {
    if (key == except) continue;
    final d = rectDistance(value, p);
    if (d < best.$2) best = (key, d);
  }
  return best;
}

/// The path list of index key [key].
List<int> _path(String key) =>
    key == 'c' ? const [] : [for (final s in key.split('.')) int.parse(s)];

void main() {
  holdFontFetches();

  group('AC6 tap selection', () {
    testWidgets(
      'a tap 20 pt right of a card selects that node after a single pump',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        String? target;
        Offset? at;
        for (final key in _rightEdgeCandidates) {
          await rig.actualSizeOn(key);
          final r = rig.rectOf(key);
          final p = Offset(r.right + 20, r.center.dy);
          if (!rig.visibleMapRect.deflate(4).contains(p)) continue;
          if (_nearestOther(rig, p, key).$2 <= 24) continue;
          target = key;
          at = p;
          break;
        }
        expect(target, isNotNull, reason: 'a card with room at its right');
        expect(rig.ms().selection, isNull);

        await tester.tapAt(at!);
        await tester.pump();

        expect(rig.ms().selection, _path(target!), reason: 'selected at once');
      },
      variant: _ios,
    );

    for (final (name, gap, selects) in [
      ('a tap 22 pt right of a card still selects that node', 22.0, true),
      (
        'a tap 22 and a half pt right of a card clears the selection',
        22.5,
        false,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileMap(tester);
        String? target;
        for (final key in _rightEdgeCandidates) {
          await rig.actualSizeOn(key);
          final r = rig.rectOf(key);
          final p = Offset(r.right + gap, r.center.dy);
          if (!rig.visibleMapRect.deflate(4).contains(p)) continue;
          if (_nearestOther(rig, p, key).$2 <= 24) continue;
          target = key;
          break;
        }
        expect(target, isNotNull, reason: 'a card with room at its right');
        await rig.selectNode('0.0');
        expect(rig.ms().selection, [0, 0]);
        await rig.actualSizeOn(target!);
        // Rects moved with the pan: aim again at the same gap.
        final r = rig.rectOf(target);
        final p = Offset(r.right + gap, r.center.dy);

        await tester.tapAt(p);
        await tester.pump();

        expect(
          rig.ms().selection,
          selects ? _path(target) : isNull,
          reason: '$gap pt from the card, slop 22',
        );
      }, variant: _ios);
    }

    testWidgets(
      'a tap 24 pt from every card clears the selection after a single pump',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        expect(rig.ms().selection, [2, 0]);
        final empty = rig.emptyPoint(min: 24, max: 28);

        await tester.tapAt(empty);
        await tester.pump();

        expect(rig.ms().selection, isNull, reason: 'cleared at once');
      },
      variant: _ios,
    );

    testWidgets(
      'a tap between two cards within 22 pt selects the nearer one after a single pump',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('0');
        final upper = rig.rectOf('0.0');
        final lower = rig.rectOf('0.1');
        final gap = lower.top - upper.bottom;
        expect(gap, closeTo(10, 0.5), reason: 'the phone sibling gap');
        // The test font makes the cards wide: aim 20 pt inside their left
        // edge so the tap stays on the 390 pt screen.
        final x = upper.left + 20;
        expect(x, lessThan(390), reason: 'the tap point is on screen');

        await tester.tapAt(Offset(x, upper.bottom + 2));
        await tester.pump();
        expect(rig.ms().selection, [0, 0], reason: 'nearer the upper card');

        // Past the double-tap timeout, so the next tap is a new gesture.
        await tester.pump(const Duration(milliseconds: 400));
        // Selecting may pan the map to keep the card in view: read again.
        final lowerNow = rig.rectOf('0.1');
        final x2 = lowerNow.left + 20;
        expect(x2, lessThan(390), reason: 'the tap point is on screen');
        await tester.tapAt(Offset(x2, lowerNow.top - 2));
        await tester.pump();
        expect(rig.ms().selection, [0, 1], reason: 'nearer the lower card');
      },
      variant: _ios,
    );

    testWidgets('a tap on a card selects it and shows the selection sheet', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.actualSizeOn('2.0');

      await tester.tapAt(rig.rectOf('2.0').center);
      await tester.pump();

      expect(rig.ms().selection, [2, 0]);
      await rig.settle();
      expect(rig.sheet.hitTestable(), findsOneWidget);
    }, variant: _ios);
  });

  group('AC7 a tap on the selected node edits it', () {
    testWidgets(
      'a tap on the selected node calls the edit slot once for its path and a tap on another node only selects it',
      (tester) async {
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(tester, overrides: log.overrides());
        await rig.selectNode('2.0');
        expect(rig.ms().selection, [2, 0]);
        expect(log.edits, isEmpty, reason: 'the first tap only selects');

        await tester.pump(const Duration(milliseconds: 400));
        await tapMapNode(tester, '2.0');
        expect(log.edits, ['edit:$mobileMapId:2.0']);

        await tester.pump(const Duration(milliseconds: 400));
        await tapMapNode(tester, '2.1');
        expect(rig.ms().selection, [2, 1]);
        expect(log.edits, ['edit:$mobileMapId:2.0'], reason: '0 more calls');
      },
      variant: _ios,
    );

    testWidgets('a quick double tap on a node selects it and then edits it', (
      tester,
    ) async {
      final log = MobileMapSlotLog();
      final rig = await pumpMobileMap(tester, overrides: log.overrides());
      await rig.actualSizeOn('2.0');
      final at = rig.rectOf('2.0').center;

      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 80));
      expect(rig.ms().selection, [2, 0], reason: 'the first tap selects');
      expect(log.edits, isEmpty);
      await tester.tapAt(at);
      await tester.pump();

      expect(log.edits, ['edit:$mobileMapId:2.0'], reason: 'then edits');
      expect(rig.ms().selection, [2, 0]);
    }, variant: _ios);

    testWidgets(
      'with the edit slot null a tap on the selected node keeps it selected',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        await tester.pump(const Duration(milliseconds: 400));
        await tapMapNode(tester, '2.0');
        expect(rig.ms().selection, [2, 0]);
        expect(rig.ms().editing, isNull);
        expect(find.byKey(const Key('mind-map-edit-field')), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC12 pinch, pan and the session viewport', () {
    testWidgets(
      'a pinch zooms around its focal point and runs no layout and sends no request',
      (tester) async {
        debugMobileMapLayoutRuns = 0;
        final rig = await pumpMobileMap(tester);
        expect(debugMobileMapLayoutRuns, greaterThan(0), reason: 'laid out');
        final runs = debugMobileMapLayoutRuns;
        final requests = rig.requests.length;
        final before = rig.viewport()!;
        // Room for both fingers to spread to ±80 inside the map.
        final focal = rig.emptyPoint(min: 30, inset: 90);
        final node = rig.rectOf('2');

        final a = await tester.startGesture(focal - const Offset(40, 0));
        final b = await tester.startGesture(focal + const Offset(40, 0));
        for (var i = 1; i <= 8; i++) {
          await a.moveTo(focal - Offset(40 + 5.0 * i, 0));
          await b.moveTo(focal + Offset(40 + 5.0 * i, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await a.up();
        await b.up();
        await rig.settle();

        final after = rig.viewport()!;
        final scale = after.zoom / before.zoom;
        expect(scale, closeTo(2, 0.15), reason: 'spread 80 to 160');
        // The map point under the focal point stays under it.
        final moved = rig.rectOf('2');
        final expected = focal + (node.topLeft - focal) * scale;
        expect(moved.left, closeTo(expected.dx, 2));
        expect(moved.top, closeTo(expected.dy, 2));
        expect(moved.width, closeTo(node.width * scale, 1));

        expect(debugMobileMapLayoutRuns, runs, reason: 'no layout (TD9)');
        expect(rig.requests.length, requests, reason: 'no request');
      },
      variant: _ios,
    );

    testWidgets(
      'a drag on empty space pans and runs no layout and sends no request',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(rig.view, findsOneWidget, reason: 'the map host shows');
        final runs = debugMobileMapLayoutRuns;
        final requests = rig.requests.length;
        final zoom = rig.viewport()!.zoom;
        final node = rig.rectOf('2');

        await tester.timedDragFrom(
          rig.emptyPoint(min: 30),
          const Offset(60, 80),
          const Duration(milliseconds: 300),
        );
        await rig.settle();

        final moved = rig.rectOf('2');
        expect(moved.left - node.left, closeTo(60, 20), reason: 'panned x');
        expect(moved.top - node.top, closeTo(80, 20), reason: 'panned y');
        expect(rig.viewport()!.zoom, zoom, reason: 'a pan keeps the zoom');
        expect(rig.ms().selection, isNull, reason: 'a pan selects nothing');
        expect(debugMobileMapLayoutRuns, runs, reason: 'no layout (TD9)');
        expect(rig.requests.length, requests, reason: 'no request');

        // A fold lays out again: the counter counts.
        await rig.selectNode('2.0');
        await rig.tapFold();
        expect(debugMobileMapLayoutRuns, greaterThan(runs));
      },
      variant: _ios,
    );

    testWidgets('popping the map and opening it again restores its viewport', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      expect(rig.view, findsOneWidget, reason: 'the map host shows');
      await tester.timedDragFrom(
        rig.emptyPoint(min: 30),
        const Offset(-50, 70),
        const Duration(milliseconds: 300),
      );
      await rig.settle();
      final kept = rig.viewport()!;
      final rect = rig.rectOf('2');

      await rig.tapKey('mobile-nav-back');
      expect(rig.view, findsNothing);
      await rig.openMap();

      expect(rig.viewport(), kept, reason: 'the session viewport');
      expect(rig.rectOf('2').topLeft, rect.topLeft);
    }, variant: _ios);

    testWidgets('the first open of a map fits it with a zoom of at most 1', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      expect(rig.view, findsOneWidget, reason: 'the map host shows');
      final fit = rig.viewport()!;
      expect(fit.zoom, lessThanOrEqualTo(1.0));
      expect(fit.zoom, lessThan(1.0), reason: 'Lisbon is wider than 390');
      for (final k in rig.nodeKeys) {
        expectInsideRect(rig.viewRect, rig.rectOf(k), reason: k);
      }

      // A small map fits at 100%, never larger (L27).
      await rig.tapKey('mobile-nav-back');
      await rig.openMap(mobileMapSmallId);
      final small = rig.viewport(mobileMapSmallId);
      expect(small, isNotNull, reason: 'the first open set a viewport');
      expect(small!.zoom, 1.0);
    }, variant: _ios);
  });

  group('AC15 the task box takes its press', () {
    testWidgets(
      'a tap on a task box toggles the task with one PATCH and one undo step and keeps the selection',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2');
        expect(rig.ms().selection, [2]);
        await rig.actualSizeOn('1.1');
        final card = rig.rectOf('1.1');
        final body = rig.notes.notes[mobileMapId]!.body;
        expect(body, contains('  - [ ] Book by Friday\n'));

        // The 15×15 box sits 13 in from the card's left edge.
        await tester.tapAt(Offset(card.left + 20.5, card.center.dy));
        await rig.settle();

        expect(rig.ms().selection, [2], reason: 'the selection is unchanged');
        expect(rig.editorState.contentMd, contains('  - [x] Book by Friday\n'));
        await rig.fireDebounce();
        final patches = rig.patches();
        expect(patches, hasLength(1));
        expect(
          patches.single['content_md'],
          body.replaceFirst(
            '  - [ ] Book by Friday\n',
            '  - [x] Book by Friday\n',
          ),
        );
        expect(rig.ms().canUndo, isTrue);
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'exactly one undo step');
        expect(rig.editorState.contentMd, body);
      },
      variant: _ios,
    );

    testWidgets('a tap on a done task box reopens the task', (tester) async {
      final rig = await pumpMobileMap(tester);
      await rig.actualSizeOn('0.0');
      final card = rig.rectOf('0.0');

      await tester.tapAt(Offset(card.left + 20.5, card.center.dy));
      await rig.settle();

      expect(rig.ms().selection, isNull, reason: 'the box never selects');
      expect(rig.editorState.contentMd, contains('  - [ ] Flights booked\n'));
      await rig.fireDebounce();
      expect(rig.patches(), hasLength(1));
    }, variant: _ios);
  });

  group('AC16 the link chip takes its press', () {
    testWidgets(
      'a tap on a link chip opens the linked note through MobileSelection and does not select the node',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2');
        await rig.actualSizeOn('1.0');
        final card = rig.rectOf('1.0');
        final staysGets = rig.gets(mobileMapStaysId);

        // The chip starts 13 in from the card's left edge.
        await tester.tapAt(Offset(card.left + 22, card.center.dy));
        await rig.settle();

        expect(rig.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
          mobileMapId,
          mobileMapStaysId,
        ], reason: 'MobileSelection.open pushed the linked note once');
        expect(rig.gets(mobileMapStaysId), staysGets + 1);
        expect(rig.ms().selection, [2], reason: 'the chip never selects');
        expect(rig.view.hitTestable(), findsNothing, reason: 'the note shows');
      },
      variant: _ios,
    );

    testWidgets(
      'back from the linked note returns to the map with the same selection and viewport',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2');
        await rig.actualSizeOn('1.0');
        final viewport = rig.viewport()!;
        final card = rig.rectOf('1.0');
        await tester.tapAt(Offset(card.left + 22, card.center.dy));
        await rig.settle();
        expect(rig.state.top?.noteId, mobileMapStaysId);

        await rig.tapKey('mobile-nav-back');

        expect(rig.state.top?.noteId, mobileMapId);
        expect(rig.view.hitTestable(), findsOneWidget);
        expect(rig.ms().selection, [2]);
        expect(rig.viewport(), viewport);
        expect(rig.rectOf('1.0').topLeft, card.topLeft);
        expect(rig.sheet.hitTestable(), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a link chip whose title matches no note shows the unresolved link alert',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          body: '- Where to stay\n  - [[Nowhere in particular]]\n',
        );
        await rig.actualSizeOn('0.0');
        final card = rig.rectOf('0.0');
        final stack = rig.stackLength;

        await tester.tapAt(Offset(card.left + 22, card.center.dy));
        await rig.settle();

        expect(
          find.text('No note called Nowhere in particular.'),
          findsOneWidget,
        );
        expect(rig.stackLength, stack, reason: 'nothing opened');
        expect(rig.ms().selection, isNull, reason: 'the chip never selects');
      },
      variant: _ios,
    );
  });
}
