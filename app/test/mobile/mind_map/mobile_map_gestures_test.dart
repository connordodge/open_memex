// WI #372 (C2, Spec #349 R43, R45, R47, R61; TD9; rulings D14, D17): touch on
// the phone map. A tap selects the nearest card within 22 pt at once (no
// double-tap wait) and a tap on empty space clears; a tap on the selected
// node asks the edit slot; a pinch zooms about its focal point and a drag on
// empty space pans, neither laying out again nor sending anything; the
// viewport lives for the session and the first open fits at most 100%; the
// task box and the link chip take their own press.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_slots.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_view.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Leaf nodes of the Lisbon map tried, in order, for an empty spot beside
/// a card's right edge.
const _rightEdgeCandidates = ['2.1', '0.1', '1.1', '3.1', '4.1', '2.0.1'];

/// Counts the real measurer's work (AC12: a pinch or a pan never lays out):
/// [measures] every `measure` call of every measurer built, [builds] each
/// measurer built for a text scale. Wraps the measurer the phone map builds
/// by default.
class _Wi372MeasureLog {
  int measures = 0;
  int builds = 0;

  Override get override => mobileMapMeasurerOverrideProvider.overrideWithValue((
    scaler,
  ) {
    builds++;
    return _Wi372CountingMeasurer(
      mindMapTextMeasurer(MindMapMetrics.phone, textScaler: scaler).measureText,
      this,
    );
  });
}

class _Wi372CountingMeasurer extends MindMapMeasurer {
  _Wi372CountingMeasurer(super.measureText, this.log);

  final _Wi372MeasureLog log;

  @override
  Size measure(String text, MindMapRole role) {
    log.measures++;
    return super.measure(text, role);
  }
}

/// The link chips of [node] as the painter lays them out inside the card
/// (R45): each chip's left edge from the card's left, its width and its
/// target, at zoom 1. A task box, the plain runs and the chips before it
/// push a chip right.
List<({double left, double width, String target})> _wi372Chips(
  MindMapNode node,
) {
  const m = MindMapMetrics.phone;
  final measurer = mindMapTextMeasurer(m);
  var x = m.node.padX;
  if (node.task != MindMapTask.none) x += m.taskIconSize + m.taskGap;
  final chips = <({double left, double width, String target})>[];
  for (final run in node.displayRuns) {
    final width = measurer.measure(run.text, MindMapRole.node).width;
    if (run.kind == MindMapRunKind.link) {
      final chip = m.chipWidth(width);
      chips.add((left: x, width: chip, target: run.target!));
      x += chip;
    } else {
      x += width;
    }
  }
  return chips;
}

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
        // #373 fills the edit slot by default: null it here (TEST-CHANGE).
        final rig = await pumpMobileMap(
          tester,
          overrides: [mobileMapEditSlotProvider.overrideWithValue(null)],
        );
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
        final log = _Wi372MeasureLog();
        final rig = await pumpMobileMap(tester, overrides: [log.override]);
        expect(log.measures, greaterThan(0), reason: 'laid out and measured');
        final runs = log.measures;
        final builds = log.builds;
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

        expect(log.measures, runs, reason: 'no measuring (TD9)');
        expect(log.builds, builds, reason: 'no new measurer');
        expect(rig.requests.length, requests, reason: 'no request');
      },
      variant: _ios,
    );

    testWidgets(
      'a drag on empty space pans and runs no layout and sends no request',
      (tester) async {
        final log = _Wi372MeasureLog();
        final rig = await pumpMobileMap(tester, overrides: [log.override]);
        expect(rig.view, findsOneWidget, reason: 'the map host shows');
        final runs = log.measures;
        final builds = log.builds;
        expect(runs, greaterThan(0), reason: 'laid out and measured');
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
        expect(log.measures, runs, reason: 'no measuring (TD9)');
        expect(log.builds, builds, reason: 'no new measurer');
        expect(rig.requests.length, requests, reason: 'no request');

        // A fold lays out again: the counter counts.
        await rig.selectNode('2.0');
        await rig.tapFold();
        expect(log.measures, greaterThan(runs));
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

  group('AC9 AC22 a new selection stays above the sheet (R37)', () {
    /// Shows [path] at 100% with its card centred [fromBottom] above the
    /// bottom edge of the map host, where the selection sheet will cover it.
    Future<void> showNearBottom(
      MobileMapRig rig,
      String path, {
      double fromBottom = 18,
    }) async {
      await rig.actualSizeOn(path);
      final shift =
          (rig.viewRect.bottom - fromBottom) - rig.rectOf(path).center.dy;
      final now = rig.viewport()!;
      rig.viewportApi().set(
        MindMapViewport(offset: now.offset + Offset(0, shift), zoom: 1),
      );
      await rig.settle();
    }

    testWidgets(
      'a card tapped in the band the sheet covers is panned above the sheet',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await showNearBottom(rig, '2.0');
        final before = rig.rectOf('2.0');
        expect(before.bottom, lessThan(rig.viewRect.bottom));
        expect(rig.sheet, findsNothing);

        await tapMapNode(tester, '2.0');

        expect(rig.ms().selection, [2, 0]);
        final sheetTop = tester.getRect(rig.sheet).top;
        expect(
          before.bottom,
          greaterThan(sheetTop),
          reason: 'the sheet would have covered the card',
        );
        final after = rig.rectOf('2.0');
        expect(after.bottom, lessThanOrEqualTo(sheetTop - 24 + 0.5));
        expect(after.top, greaterThanOrEqualTo(rig.viewRect.top));
        expect(after.left, closeTo(before.left, 0.5), reason: 'only vertical');
        expect(rig.viewport()!.zoom, 1.0, reason: 'it never zooms');
        expect(
          after.bottom,
          greaterThan(sheetTop - 24 - 1),
          reason: 'the least pan: it ends at the margin',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a card already above the sheet is not panned by selecting it',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('2.0');
        final offset = rig.viewport()!.offset;
        final before = rig.rectOf('2.0');

        await tapMapNode(tester, '2.0');

        expect(rig.ms().selection, [2, 0]);
        expect(rig.viewport()!.offset, offset);
        expect(rig.rectOf('2.0'), before);
      },
      variant: _ios,
    );

    testWidgets('a map reopened with a selection keeps the viewport it had', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await showNearBottom(rig, '2.0');
      await tapMapNode(tester, '2.0');
      final sheetTop = tester.getRect(rig.sheet).top;
      // The person pans the card back under the sheet.
      final now = rig.viewport()!;
      rig.viewportApi().set(
        MindMapViewport(offset: now.offset + const Offset(0, 60), zoom: 1),
      );
      await rig.settle();
      expect(rig.rectOf('2.0').bottom, greaterThan(sheetTop));
      final kept = rig.viewport()!;
      final rect = rig.rectOf('2.0');

      unawaited(rig.selection.selectTab(MobileTab.today));
      await rig.settle();
      expect(rig.view, findsNothing, reason: 'Today shows');
      unawaited(rig.selection.selectTab(MobileTab.notes));
      await rig.settle();

      expect(rig.view.hitTestable(), findsOneWidget);
      expect(rig.ms().selection, [2, 0], reason: 'the selection is kept');
      expect(rig.sheet, findsOneWidget);
      expect(rig.viewport(), kept, reason: 'the viewport did not move');
      expect(rig.rectOf('2.0').topLeft, rect.topLeft);
    }, variant: _ios);
  });

  group('AC6 AC15 AC16 touch hits at the fit zoom a map opens at', () {
    // Pack 372: task box 15 at 13 in from a node card's left; link chip 21
    // tall at 13 in. The press slop round both is 4 screen pt (D14); every
    // number scales with the map's zoom, which a first open sets below 1.
    const m = MindMapMetrics.phone;
    final padX = m.node.padX;
    final box = m.taskIconSize;
    // A map narrow enough that its fit zoom (about 0.6) keeps the 15 pt box
    // and the 21 pt chip big enough to tell scaled from unscaled hit rects.
    const narrow = '- Plans\n  - [ ] Book soon\n  - [[Lisbon stays]]\n';

    for (final (name, dx, dy, toggles)
        in <(String, double Function(double), double Function(double), bool)>[
          (
            'a tap on the centre of a task box at the fit zoom toggles the task',
            (z) => (padX + box / 2) * z,
            (z) => 0.0,
            true,
          ),
          (
            'a tap 3 pt left of a task box at the fit zoom is still on its press slop',
            (z) => padX * z - 3,
            (z) => 0.0,
            true,
          ),
          (
            'a tap 5 and a half pt right of a task box at the fit zoom only selects the node',
            (z) => (padX + box) * z + 5.5,
            (z) => 0.0,
            false,
          ),
          (
            'a tap 5 pt below a task box at the fit zoom only selects the node',
            (z) => (padX + box / 2) * z,
            (z) => box / 2 * z + 5,
            false,
          ),
        ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileMap(tester, title: 'Trip', body: narrow);
        final zoom = rig.viewport()!.zoom;
        expect(zoom, inInclusiveRange(0.45, 0.8), reason: 'the fit zoom');
        final card = rig.rectOf('0.0');
        final body = rig.notes.notes[mobileMapId]!.body;
        expect(body, contains('  - [ ] Book soon\n'));

        await tester.tapAt(
          Offset(card.left + dx(zoom), card.center.dy + dy(zoom)),
        );
        await rig.settle();

        if (toggles) {
          expect(rig.editorState.contentMd, contains('  - [x] Book soon\n'));
          expect(rig.ms().selection, isNull, reason: 'the box never selects');
          await rig.fireDebounce();
          expect(rig.patches(), hasLength(1));
        } else {
          expect(rig.editorState.contentMd, body, reason: 'not toggled');
          expect(rig.ms().selection, [0, 0], reason: 'the card took it');
          await rig.fireDebounce();
          expect(rig.patches(), isEmpty);
        }
      }, variant: _ios);
    }

    for (final (name, dx, dy, follows)
        in <
          (
            String,
            double Function(double, double),
            double Function(double),
            bool,
          )
        >[
          (
            'a tap on the centre of a link chip at the fit zoom opens the linked note',
            (z, w) => (padX + w / 2) * z,
            (z) => 0.0,
            true,
          ),
          (
            'a tap 3 pt left of a link chip at the fit zoom is still on its press slop',
            (z, w) => padX * z - 3,
            (z) => 0.0,
            true,
          ),
          (
            'a tap 3 pt right of a link chip at the fit zoom is still on its press slop',
            (z, w) => (padX + w) * z + 3,
            (z) => 0.0,
            true,
          ),
          (
            'a tap 5 and a half pt right of a link chip at the fit zoom only selects the node',
            (z, w) => (padX + w) * z + 5.5,
            (z) => 0.0,
            false,
          ),
          (
            'a tap 5 pt below a link chip at the fit zoom only selects the node',
            (z, w) => (padX + w / 2) * z,
            (z) => m.chipHeight / 2 * z + 5,
            false,
          ),
        ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileMap(tester, title: 'Trip', body: narrow);
        final zoom = rig.viewport()!.zoom;
        expect(zoom, inInclusiveRange(0.45, 0.8), reason: 'the fit zoom');
        final chip = m.chipWidth(
          mindMapTextMeasurer(m)
              .measure('Lisbon stays', MindMapRole.node)
              .width,
        );
        final card = rig.rectOf('0.1');

        await tester.tapAt(
          Offset(card.left + dx(zoom, chip), card.center.dy + dy(zoom)),
        );
        await rig.settle();

        expect(
          rig.state.top?.noteId,
          follows ? mobileMapStaysId : mobileMapId,
          reason: follows ? 'the chip opened its note' : 'the card took it',
        );
        expect(rig.ms().selection, follows ? isNull : [0, 1]);
      }, variant: _ios);
    }

    for (final (name, gap, selects) in [
      ('a tap 20 pt above the top card at the fit zoom selects it', 20.0, true),
      (
        'a tap 22 and a half pt above the top card at the fit zoom clears the selection',
        22.5,
        false,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(rig.viewport()!.zoom, lessThan(0.75), reason: 'the fit zoom');
        if (!selects) {
          // Something selected to clear: the Pastéis de nata card.
          await tester.tapAt(rig.rectOf('2.0').center);
          await rig.settle();
          expect(rig.ms().selection, [2, 0]);
        }
        var top = rig.nodeKeys.first;
        for (final k in rig.nodeKeys) {
          if (rig.rectOf(k).top < rig.rectOf(top).top) top = k;
        }
        final card = rig.rectOf(top);
        final at = Offset(card.center.dx, card.top - gap);
        expect(
          at.dy,
          greaterThan(rig.viewRect.top + 1),
          reason: 'room above the top card',
        );
        for (final k in rig.nodeKeys) {
          expect(
            rectDistance(rig.rectOf(k), at),
            greaterThanOrEqualTo(gap - 0.01),
            reason: 'no card nearer than the top one',
          );
        }

        await tester.tapAt(at);
        await tester.pump();

        expect(
          rig.ms().selection,
          selects ? _path(top) : isNull,
          reason: '$gap screen pt from the card, slop 22',
        );
      }, variant: _ios);
    }
  });

  group('AC16 a link chip lies where the painter draws it', () {
    const body =
        '- Plans\n'
        '  - [ ] Read [[Lisbon stays]] and [[Packing list]]\n';

    testWidgets(
      'on a task node with leading text and two links the first chip follows its link and the second only selects the node',
      (tester) async {
        final rig = await pumpMobileMap(tester, body: body);
        final doc = MindMapDocument.parse(lisbonTitle, body);
        final node = doc.central.children.single.children.single;
        final chips = _wi372Chips(node);
        expect(chips.map((c) => c.target), ['Lisbon stays', 'Packing list']);
        final zoom = rig.viewport()!.zoom;
        expect(zoom, lessThan(0.75), reason: 'the fit zoom');
        final card = rig.rectOf('0.0');
        final cy = card.center.dy;
        double at(double x) => card.left + x * zoom;
        final first = chips[0];
        final second = chips[1];

        // The painter draws the first chip's fill where the test computed it.
        final inside = await rig.pixels(
          Rect.fromLTWH(at(first.left + first.width - 1), cy, 1, 1),
        );
        final outside = await rig.pixels(
          Rect.fromLTWH(at(first.left) - 3, cy, 1, 1),
        );
        expect(
          inside.toList(),
          isNot(outside.toList()),
          reason: 'the chip fill is drawn inside the computed rect',
        );

        for (final x in [
          first.left - 2 / zoom,
          first.left + first.width / 2,
          first.left + first.width + 2 / zoom,
        ]) {
          await tester.tapAt(Offset(at(x), cy));
          await rig.settle();
          expect(
            rig.state.top?.noteId,
            mobileMapStaysId,
            reason: 'a tap at ${x.toStringAsFixed(1)} of the card is the chip',
          );
          expect(rig.ms().selection, isNull);
          await rig.tapKey('mobile-nav-back');
          expect(rig.state.top?.noteId, mobileMapId);
        }

        final stack = rig.stackLength;
        await tester.tapAt(Offset(at(second.left + second.width / 2), cy));
        await rig.settle();
        expect(rig.stackLength, stack, reason: 'the second chip opens nothing');
        expect(rig.ms().selection, [0, 0], reason: 'it selects the node');
      },
      variant: _ios,
    );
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
