// WI #359 (A5, Spec #349 R25, R33, R37, R43, R90, R91, TD9, L27; rulings
// D14, D17, D18): the Map view's canvas: node boxes, selection, the viewport
// (fit on first open, session memory, the API), pan and zoom without
// layout, the cluster, reflow and keeping the selection in view.
//
// Pixel probes (D14, D14a) read the rendered frame just outside a card edge
// at its centre column.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

/// Three main branches, one with a child: small enough to open at 100%.
const _small =
    '- Getting there\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '- Eat & drink\n';

/// The central node and two main branches.
const _three = '- Alpha\n- Beta\n';

/// Two main branches with chains of long cards five deep: far wider than
/// the window.
String _wide() {
  final b = StringBuffer();
  for (final side in ['East', 'West']) {
    for (var d = 0; d < 5; d++) {
      b.writeln(
        '${'  ' * d}- $side branch level $d with a long label of words',
      );
    }
  }
  return b.toString();
}

/// Right layout: Alpha (three children) above Omega.
const _alphaOmega =
    '- Alpha\n'
    '  - a one\n'
    '  - a two\n'
    '  - a three\n'
    '- Omega\n';

/// Right layout: Alpha with twenty children (folded) above Omega.
String _tall() => [
  '- Alpha',
  for (var i = 0; i < 20; i++) '  - child $i',
  '- Omega',
  '',
].join('\n');

const _right = MindMapViewState(layout: MindMapLayoutStyle.right);

final _tallFolded = MindMapViewState(
  layout: MindMapLayoutStyle.right,
  collapsed: [
    ['Alpha'],
  ],
);

/// The D1 boxes (Miradouros folded: its four descendants have none).
const _d1Keys = [
  'c',
  '0',
  '0.0',
  '0.1',
  '1',
  '1.0',
  '1.1',
  '2',
  '2.0',
  '2.0.0',
  '2.0.1',
  '2.1',
  '3',
  '3.0',
  '3.1',
  '3.2',
  '4',
  '4.0',
  '4.0.0',
  '4.1',
];

List<int> _rgb(Color c) => [
  (c.r * 255).round(),
  (c.g * 255).round(),
  (c.b * 255).round(),
];

/// The selection ring's accent (#7CFFB2), not a branch hue or a card.
bool _accentLike(Color c) {
  final v = _rgb(c);
  return v[1] > 200 && v[0] < 170 && v[2] > 120 && v[2] < 215;
}

Matcher get _isAccent =>
    predicate<Color>(_accentLike, 'the accent selection ring');

/// Every box inside [area] (0.5 px slack).
void _expectInside(Rect area, Iterable<Rect> boxes, {String? reason}) {
  for (final b in boxes) {
    expect(
      area.inflate(0.5).contains(b.topLeft) &&
          area.inflate(0.5).contains(b.bottomRight),
      isTrue,
      reason: '${reason ?? 'box'} $b inside $area',
    );
  }
}

void _expectRect(
  Rect actual,
  Rect expected, {
  double within = 0.5,
  String? reason,
}) {
  expect(actual.left, closeTo(expected.left, within), reason: reason);
  expect(actual.top, closeTo(expected.top, within), reason: reason);
  expect(actual.width, closeTo(expected.width, within), reason: reason);
  expect(actual.height, closeTo(expected.height, within), reason: reason);
}

void main() {
  holdFontFetches();

  group('node boxes (D14, R91)', () {
    testWidgets(
      'every visible node has a box and a folded branch has none below it',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        expect(h.nodeKeys, unorderedEquals(_d1Keys));
        for (final hidden in ['3.2.0', '3.2.1', '3.2.2', '3.2.2.0']) {
          expect(h.node(hidden), findsNothing, reason: hidden);
        }
        // Unfolding Miradouros gives its four descendants boxes.
        h.map.run(const ToggleFold([3, 2]));
        await h.settle();
        expect(
          h.nodeKeys,
          unorderedEquals([..._d1Keys, '3.2.0', '3.2.1', '3.2.2', '3.2.2.0']),
        );
      },
    );

    testWidgets(
      'each node box sits on its card rect at the current zoom and text scale',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        // The workspace pump lays text out at scale 0.5 (app_harness): the
        // view's measurer is the painter's at the MediaQuery text scale.
        final doc = MindMapDocument.parse(
          lisbonTitle,
          lisbonBody(ginjinha: false),
        );
        final layout = layoutMindMap(
          doc,
          lisbonViewState(MindMapLayoutStyle.balanced).forDocument(doc),
          MindMapMetrics.desktop,
          mindMapTextMeasurer(
            MindMapMetrics.desktop,
            textScaler: const TextScaler.linear(0.5),
          ),
        );
        final z = h.viewport!.zoom;
        final origin = h.canvasRect.topLeft + h.viewport!.offset;
        for (final key in _d1Keys) {
          final card = layout.nodes[key]!.rect;
          _expectRect(
            h.rectOf(key),
            Rect.fromLTWH(
              origin.dx + card.left * z,
              origin.dy + card.top * z,
              card.width * z,
              card.height * z,
            ),
            within: 0.75,
            reason: key,
          );
        }
      },
    );
  });

  group('selection (R25)', () {
    testWidgets(
      'clicking a node selects it with the accent ring and clicking empty space clears it',
      (tester) async {
        final h = await pumpMindMap(tester, body: _small);
        expect(h.view, findsOneWidget);
        final r = h.rectOf('0');
        final probe = Offset(r.center.dx, r.top - 1);
        expect(await h.pixel(probe), isNot(_isAccent));
        expect(h.ms.selection, isNull);

        await h.tapNode('0');
        expect(h.ms.selection, [0]);
        expect(await h.pixel(probe), _isAccent);

        await h.tapEmpty();
        expect(h.ms.selection, isNull);
        expect(await h.pixel(probe), isNot(_isAccent));
      },
    );

    testWidgets('clicking another node moves the selection', (tester) async {
      final h = await pumpMindMap(tester, body: _small);
      await h.tapNode('0');
      await h.tapNode('0.0');
      expect(h.ms.selection, [0, 0]);
      await h.tapNode('c');
      expect(h.ms.selection, isEmpty);
    });
  });

  group('viewport (R43, L27, D17)', () {
    testWidgets('a three node map opens at 100 percent', (tester) async {
      final h = await pumpMindMap(tester, body: _three);
      expect(h.view, findsOneWidget);
      expect(h.viewport!.zoom, 1.0);
      expect(h.textUnder(h.byKey('mind-map-zoom-label')), '100%');
      _expectInside(h.canvasRect, [for (final k in h.nodeKeys) h.rectOf(k)]);
    });

    testWidgets(
      'a map wider than the viewport opens below 100 percent with its bounds inside the viewport',
      (tester) async {
        final h = await pumpMindMap(tester, body: _wide());
        expect(h.view, findsOneWidget);
        final zoom = h.viewport!.zoom;
        expect(zoom, lessThan(1.0));
        expect(zoom, greaterThanOrEqualTo(kMindMapMinZoom));
        expect(h.nodeKeys, hasLength(11));
        _expectInside(h.canvasRect, [for (final k in h.nodeKeys) h.rectOf(k)]);
        expect(
          h.textUnder(h.byKey('mind-map-zoom-label')),
          '${(zoom * 100).round()}%',
        );
      },
    );

    testWidgets(
      'pan then switch to another tab and back keeps the offset and the zoom',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final fitted = h.rectOf('c');
        await tester.dragFrom(
          h.rectOf('c').center,
          const Offset(120, 80),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        final panned = h.rectOf('c');
        expect((panned.topLeft - fitted.topLeft).distance, greaterThan(50));
        final kept = h.viewport!;

        await h.openTab(const NoteTab(mindMapPumpTextId));
        expect(h.view, findsNothing);
        await h.openTab(const NoteTab(mindMapPumpId));
        expect(h.view, findsOneWidget);
        _expectRect(h.rectOf('c'), panned);
        expect(h.viewport!.zoom, kept.zoom);
        expect(h.viewport!.offset.dx, closeTo(kept.offset.dx, 0.01));
        expect(h.viewport!.offset.dy, closeTo(kept.offset.dy, 0.01));
      },
    );

    testWidgets('a fresh ProviderContainer fits the map again', (tester) async {
      final first = await pumpMindMap(tester);
      expect(first.view, findsOneWidget);
      final fitted = first.rectOf('c');
      await tester.dragFrom(
        first.rectOf('c').center,
        const Offset(-140, 60),
        kind: PointerDeviceKind.mouse,
      );
      await first.settle();
      expect(
        (first.rectOf('c').topLeft - fitted.topLeft).distance,
        greaterThan(50),
      );

      // Unmount the first scope so its container timers are cancelled before
      // the second container is mounted (riverpod reuses the scope element).
      await tester.pumpWidget(const SizedBox());
      final second = await pumpMindMap(tester);
      expect(identical(second.container, first.container), isFalse);
      _expectRect(second.rectOf('c'), fitted);
    });

    testWidgets(
      'the viewport API centres a node, steps zoom, shows actual size and fits',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final fit = h.viewport!.zoom;

        h.viewportApi.centreOn(const [2, 0]);
        await h.settle();
        final centre = h.canvasRect.center;
        expect(h.rectOf('2.0').center.dx, closeTo(centre.dx, 1));
        expect(h.rectOf('2.0').center.dy, closeTo(centre.dy, 1));
        expect(h.viewport!.zoom, fit, reason: 'centring keeps the zoom');

        h.viewportApi.zoomIn();
        await h.settle();
        expect(h.viewport!.zoom, closeTo(fit * kMindMapZoomStep, 1e-9));
        h.viewportApi.actualSize();
        await h.settle();
        expect(h.viewport!.zoom, 1.0);
        expect(h.textUnder(h.byKey('mind-map-zoom-label')), '100%');
        h.viewportApi.zoomOut();
        await h.settle();
        expect(h.viewport!.zoom, closeTo(1 / kMindMapZoomStep, 1e-9));
        expect(h.textUnder(h.byKey('mind-map-zoom-label')), '80%');

        h.viewportApi.zoomToFit();
        await h.settle();
        expect(h.viewport!.zoom, closeTo(fit, 1e-9));
        expect(h.viewport!.zoom, lessThanOrEqualTo(1.0));
        _expectInside(h.canvasRect, [for (final k in h.nodeKeys) h.rectOf(k)]);
      },
    );
  });

  group('pan and zoom (TD9, R90)', () {
    testWidgets('panning and zooming run layout zero times', (tester) async {
      debugMindMapLayoutRuns = 0;
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      expect(
        debugMindMapLayoutRuns,
        greaterThan(0),
        reason: 'the open laid out',
      );
      final runs = debugMindMapLayoutRuns;
      var before = h.viewport!;

      // A drag on the central node pans.
      await tester.dragFrom(
        h.rectOf('c').center,
        const Offset(90, -40),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      expect(h.viewport!.offset, isNot(before.offset));
      before = h.viewport!;

      // ⌘-scroll zooms.
      final mouse = TestPointer(7, PointerDeviceKind.mouse);
      final at = h.emptyPoint();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await h.settle();
      expect(h.viewport!.zoom, isNot(before.zoom));
      before = h.viewport!;

      // The cluster's + and − zoom.
      await tester.tap(
        h.byKey('mind-map-zoom-in'),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      await tester.tap(
        h.byKey('mind-map-zoom-out'),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      expect(
        debugMindMapLayoutRuns,
        runs,
        reason: 'pan and zoom never lay out',
      );

      // A fold lays out again (the counter counts).
      h.map.run(const ToggleFold([3]));
      await h.settle();
      expect(debugMindMapLayoutRuns, greaterThan(runs));
    });

    testWidgets('trackpad scroll pans and a pinch zooms the map', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      final pad = TestPointer(8, PointerDeviceKind.trackpad);
      final at = h.emptyPoint();
      final start = h.viewport!;

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(
        pad.panZoomUpdate(at, pan: const Offset(60, 40)),
      );
      await tester.sendEventToBinding(pad.panZoomEnd());
      await h.settle();
      final panned = h.viewport!;
      expect(panned.zoom, start.zoom, reason: 'a two-finger scroll only pans');
      expect(panned.offset.dx, closeTo(start.offset.dx + 60, 1e-6));
      expect(panned.offset.dy, closeTo(start.offset.dy + 40, 1e-6));

      // A pinch zooms by its scale about the fingers.
      final local = at - h.canvasRect.topLeft;
      final under = panned.toMap(local);
      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 1.5));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await h.settle();
      final pinched = h.viewport!;
      expect(pinched.zoom, closeTo(panned.zoom * 1.5, 1e-9));
      expect(pinched.toMap(local).dx, closeTo(under.dx, 1e-6));
      expect(pinched.toMap(local).dy, closeTo(under.dy, 1e-6));
    });

    testWidgets('a trackpad pinch stops at the zoom limits', (tester) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      final pad = TestPointer(11, PointerDeviceKind.trackpad);
      final at = h.emptyPoint();

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 100));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await h.settle();
      expect(h.viewport!.zoom, kMindMapMaxZoom);

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 0.0001));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await h.settle();
      expect(h.viewport!.zoom, kMindMapMinZoom);
    });

    testWidgets(
      'a trackpad scroll and pinch that start over a node pan and zoom the map',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final pad = TestPointer(10, PointerDeviceKind.trackpad);
        final at = h.rectOf('0').center;
        final start = h.viewport!;

        await tester.sendEventToBinding(pad.panZoomStart(at));
        await tester.sendEventToBinding(
          pad.panZoomUpdate(at, pan: const Offset(-50, 30)),
        );
        await tester.sendEventToBinding(pad.panZoomEnd());
        await h.settle();
        final panned = h.viewport!;
        expect(panned.zoom, start.zoom);
        expect(panned.offset.dx, closeTo(start.offset.dx - 50, 1e-6));
        expect(panned.offset.dy, closeTo(start.offset.dy + 30, 1e-6));
        expect(h.ms.selection, isNull, reason: 'a scroll does not select');

        // Over a node the pinch zooms too (the node is at the fingers).
        final over = h.rectOf('0').center;
        final local = over - h.canvasRect.topLeft;
        final under = panned.toMap(local);
        await tester.sendEventToBinding(pad.panZoomStart(over));
        await tester.sendEventToBinding(pad.panZoomUpdate(over, scale: 0.5));
        await tester.sendEventToBinding(pad.panZoomEnd());
        await h.settle();
        expect(h.viewport!.zoom, closeTo(panned.zoom * 0.5, 1e-9));
        expect(h.viewport!.toMap(local).dx, closeTo(under.dx, 1e-6));
        expect(h.viewport!.toMap(local).dy, closeTo(under.dy, 1e-6));
      },
    );
  });

  group('mouse wheel and keeping in view (R37, R43)', () {
    testWidgets(
      'a mouse wheel pans and with command it zooms about the pointer',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final wheel = TestPointer(9, PointerDeviceKind.mouse);
        final at = h.canvasRect.center + const Offset(120, 40);
        await tester.sendEventToBinding(wheel.hover(at));
        final start = h.viewport!;

        await tester.sendEventToBinding(wheel.scroll(const Offset(30, 50)));
        await h.settle();
        expect(h.viewport!.zoom, start.zoom, reason: 'a plain wheel only pans');
        expect(h.viewport!.offset.dx, closeTo(start.offset.dx - 30, 1e-6));
        expect(h.viewport!.offset.dy, closeTo(start.offset.dy - 50, 1e-6));

        final before = h.viewport!;
        final local = at - h.canvasRect.topLeft;
        final under = before.toMap(local);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendEventToBinding(wheel.scroll(const Offset(0, -120)));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await h.settle();
        final zoomed = h.viewport!;
        expect(
          zoomed.zoom,
          greaterThan(before.zoom),
          reason: 'wheel up zooms in',
        );
        final seen = zoomed.offset + under * zoomed.zoom;
        expect(seen.dx, closeTo(local.dx, 1e-6));
        expect(seen.dy, closeTo(local.dy, 1e-6));
        expect(zoomed.offset, isNot(before.offset));
      },
    );

    testWidgets('keeping a rect in view moves the least and leaves a margin', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      final area = h.canvasRect;
      final vp = h.viewport!;
      final card = h.rectOf('2');
      Rect mapRect(Rect screen) => Rect.fromPoints(
        vp.toMap(screen.topLeft - area.topLeft),
        vp.toMap(screen.bottomRight - area.topLeft),
      );

      // Already inside: nothing moves.
      final inside = vp.offset;
      h.viewportApi.keepInView(mapRect(card));
      expect(h.viewport!.offset, inside);

      // A rect below the bottom edge ends a margin above it, panned only
      // along y.
      final below = mapRect(card)
          .shift(Offset(0, (area.bottom - card.top + 200) / vp.zoom));
      h.viewportApi.keepInView(below);
      await h.settle();
      final moved = h.viewport!;
      expect(moved.zoom, vp.zoom);
      expect(moved.offset.dx, vp.offset.dx);
      expect(
        moved.toView(below).bottom,
        closeTo(area.height - kMindMapKeepInViewMargin, 1e-6),
      );

      // A rect left of the area ends a margin inside its left edge.
      final left = mapRect(card)
          .shift(Offset(-(card.left - area.left + 500) / vp.zoom, 0));
      h.viewportApi.keepInView(left);
      final shifted = h.viewport!;
      expect(
        shifted.toView(left).left,
        closeTo(kMindMapKeepInViewMargin, 1e-6),
      );
    });
  });

  group('cluster (R33, R48)', () {
    testWidgets(
      'Undo is disabled on a fresh map, enabled after a fold and undoes on tap',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final undo = h.byKey('mind-map-undo');
        expect(h.textUnder(undo), 'Undo⌘Z');
        expect(
          tester.getSemantics(undo),
          isSemantics(hasEnabledState: true, isEnabled: false),
        );
        await tester.tap(undo, kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.nodeKeys, unorderedEquals(_d1Keys), reason: 'nothing undone');

        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(h.node('3.0'), findsNothing);
        expect(
          tester.getSemantics(undo),
          isSemantics(hasEnabledState: true, isEnabled: true),
        );

        await tester.tap(undo, kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.nodeKeys, unorderedEquals(_d1Keys));
        expect(h.ms.canUndo, isFalse);
        expect(
          tester.getSemantics(undo),
          isSemantics(hasEnabledState: true, isEnabled: false),
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'plus and minus step the zoom by a quarter and update the percent label',
      (tester) async {
        final h = await pumpMindMap(tester, body: _three);
        expect(h.view, findsOneWidget);
        expect(h.viewport!.zoom, 1.0);
        final label = h.byKey('mind-map-zoom-label');
        final plus = h.byKey('mind-map-zoom-in');
        final minus = h.byKey('mind-map-zoom-out');
        Future<void> tap(Finder f) async {
          await tester.tap(f, kind: PointerDeviceKind.mouse);
          await h.settle();
        }

        final central = h.rectOf('c');
        await tap(plus);
        expect(h.viewport!.zoom, closeTo(1.25, 1e-9));
        expect(h.textUnder(label), '125%');
        expect(h.rectOf('c').width, closeTo(central.width * 1.25, 0.5));
        await tap(minus);
        expect(h.viewport!.zoom, closeTo(1.0, 1e-9));
        expect(h.textUnder(label), '100%');
        await tap(minus);
        expect(h.viewport!.zoom, closeTo(0.8, 1e-9));
        expect(h.textUnder(label), '80%');

        for (var i = 0; i < 20; i++) {
          await tap(plus);
        }
        expect(h.viewport!.zoom, kMindMapMaxZoom);
        expect(h.textUnder(label), '400%');
        for (var i = 0; i < 40; i++) {
          await tap(minus);
        }
        expect(h.viewport!.zoom, kMindMapMinZoom);
        expect(h.textUnder(label), '10%');
      },
    );

    testWidgets('fit fits the whole map in the viewport', (tester) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      final fit = h.viewport!.zoom;
      final fitted = h.rectOf('c');
      for (var i = 0; i < 3; i++) {
        await tester.tap(
          h.byKey('mind-map-zoom-in'),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
      }
      await tester.dragFrom(
        h.rectOf('c').center,
        const Offset(200, 120),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      expect(h.viewport!.zoom, greaterThan(fit));

      await tester.tap(h.byKey('mind-map-fit'), kind: PointerDeviceKind.mouse);
      await h.settle();
      expect(h.viewport!.zoom, closeTo(fit, 1e-9));
      _expectRect(h.rectOf('c'), fitted);
      _expectInside(h.canvasRect, [for (final k in h.nodeKeys) h.rectOf(k)]);
    });
  });

  group('reflow (R37, D18)', () {
    testWidgets(
      'with a 200 ms reflow a node moved by a fold is between its rects at 100 ms and at the new rect at 200 ms',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          body: _alphaOmega,
          viewState: _right,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        expect(h.view, findsOneWidget);
        final old = h.rectOf('1');
        h.map.run(const ToggleFold([0]));
        await tester.pump();
        _expectRect(h.rectOf('1'), old, reason: 'the reflow has only begun');
        await tester.pump(const Duration(milliseconds: 100));
        final mid = h.rectOf('1');
        await tester.pump(const Duration(milliseconds: 100));
        final at200 = h.rectOf('1');
        await tester.pump(const Duration(milliseconds: 500));
        final end = h.rectOf('1');

        expect(
          (end.top - old.top).abs(),
          greaterThan(10),
          reason: 'Omega moves',
        );
        final lo = math.min(old.top, end.top);
        final hi = math.max(old.top, end.top);
        expect(mid.top, greaterThan(lo + 1));
        expect(mid.top, lessThan(hi - 1));
        _expectRect(at200, end);
      },
    );

    for (final (name, features) in [
      (
        'with Reduce Motion a fold reflows on the next frame',
        const FakeAccessibilityFeatures(reduceMotion: true),
      ),
      (
        'with Remove animations a fold reflows on the next frame',
        const FakeAccessibilityFeatures(disableAnimations: true),
      ),
    ]) {
      testWidgets(name, (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final h = await pumpMindMap(
          tester,
          body: _alphaOmega,
          viewState: _right,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        expect(h.view, findsOneWidget);
        final old = h.rectOf('1');
        h.map.run(const ToggleFold([0]));
        await tester.pump();
        final next = h.rectOf('1');
        await tester.pump(const Duration(milliseconds: 500));
        final end = h.rectOf('1');
        expect((end.top - old.top).abs(), greaterThan(10));
        _expectRect(next, end);
      });
    }
  });

  group('selection stays in view (R37)', () {
    testWidgets(
      'after a fold that would move the selected node out of view it stays inside the viewport',
      (tester) async {
        final h = await pumpMindMap(tester, body: _tall(), viewState: _right);
        expect(h.view, findsOneWidget);
        await h.tapNode('1');
        expect(h.ms.selection, [1]);
        h.viewportApi.actualSize();
        await h.settle();
        final area = h.canvasRect;
        final dy = (area.top + 70) - h.rectOf('1').top;
        await tester.dragFrom(
          h.rectOf('c').center,
          Offset(0, dy),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        final before = h.rectOf('1');
        _expectInside(area, [before], reason: 'Omega before');
        final offset = h.viewport!.offset;

        // Folding Alpha's twenty children pulls Omega far up, out of view.
        h.map.run(const FoldSiblings([1]));
        await h.settle(10);
        expect(h.ms.selection, [1]);
        final after = h.rectOf('1');
        _expectInside(area, [after], reason: 'Omega after the fold');
        expect(
          h.viewport!.offset,
          isNot(offset),
          reason: 'the map panned to keep Omega in view',
        );
        // The least pan: Omega ends near the edge it left by, not centred.
        expect(after.top - area.top, lessThan(60));
      },
    );

    testWidgets('without a selection a fold never pans the map', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        body: _tall(),
        viewState: _tallFolded,
      );
      expect(h.view, findsOneWidget);
      final central = h.rectOf('c');
      final offset = h.viewport!.offset;
      h.map.run(const ToggleFold([0]));
      await h.settle(10);
      expect(h.viewport!.offset, offset);
      _expectRect(h.rectOf('c'), central);
    });
  });
}
