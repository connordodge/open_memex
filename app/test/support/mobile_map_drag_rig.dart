// WI #375 (C5, Spec #349 R61, R65, R70-R73; rulings D14, D16, D17): drag
// helpers over C2's phone map pump (`mobile_map_pump.dart`).
//
// The map is laid out with the boards' text widths at the real measurer's
// heights (A3 AC23 / ruling L-C2-Q2) through C2's
// `mobileMapMeasurerOverrideProvider`, so the cards sit where boards P2 and
// P5-P5e draw them; the measurer counts every measure call (AC12: no layout
// on drag hover or auto-scroll). A drag here is a touch long-press on a card
// (450 ms on both the app clock and the frame clock, pack 375), then a move.
// Preconditions read A3's `dropOutcomeAt` over the layout the map shows.
// Invented note text only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_view.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import '../mind_map/mind_map_layout_fixtures.dart';
import 'mind_map_drag_rig.dart';
import 'mobile_map_pump.dart';

export 'mind_map_drag_rig.dart'
    show
        Wi375Pointer,
        wi375Between,
        wi375Cancel,
        wi375MoveInto,
        wi375Path,
        wi375Refused,
        wi375Squash,
        wi375ToRight;

/// The long-press time (pack 375, lead default).
const wi375LongPress = Duration(milliseconds: 450);

/// A measurer that counts every [measure] call.
class Wi375CountingMeasurer extends MindMapMeasurer {
  Wi375CountingMeasurer(super.measureText);

  int calls = 0;

  @override
  Size measure(String text, MindMapRole role) {
    calls++;
    return super.measure(text, role);
  }
}

/// The boards' text widths at the real phone measurer's heights.
Wi375CountingMeasurer wi375BoardMeasurer(TextScaler scaler) {
  final widths = boardTextWidths();
  final real = mindMapTextMeasurer(MindMapMetrics.phone, textScaler: scaler);
  return Wi375CountingMeasurer((text, role) {
    final size = real.measure(text, role);
    return Size(widths[text] ?? size.width, size.height);
  });
}

/// A pumped phone map and the measurer its view lays out with.
class Wi375Phone {
  Wi375Phone(this.rig, this.measurers);

  final MobileMapRig rig;

  /// Every measurer the view asked for (one per text scale).
  final List<Wi375CountingMeasurer> measurers;

  /// Measure calls by the view so far.
  int get measureCalls => measurers.fold(0, (n, m) => n + m.calls);

  WidgetTester get tester => rig.tester;

  Finder get ghost => rig.byKey('mind-map-drag-ghost');
  Finder get pill => rig.byKey('mind-map-drop-pill');
  Finder get tabBar => find.byType(MobileTabBar).hitTestable();

  bool get dragShown =>
      ghost.evaluate().isNotEmpty || pill.evaluate().isNotEmpty;

  /// The pill's words, whitespace removed.
  String get pillWords {
    expect(pill, findsOneWidget, reason: 'the drop pill shows');
    return wi375Squash(rig.textsUnder(pill).join());
  }

  void expectPill(String words) =>
      expect(pillWords, wi375Squash(words), reason: 'the pill reads $words');

  TextScaler get _scaler => MediaQuery.textScalerOf(tester.element(rig.view));

  /// The layout the map shows, rebuilt with a fresh board measurer.
  MindMapLayout shownLayout() {
    final ms = rig.ms();
    return layoutMindMap(
      ms.doc,
      ms.viewState.forDocument(ms.doc),
      MindMapMetrics.phone,
      wi375BoardMeasurer(_scaler),
    );
  }

  /// The map point under global point [p].
  Offset toMap(Offset p) => rig.viewport()!.toMap(p - rig.viewRect.topLeft);

  /// A3's outcome for dragging [dragged] (index key) to global [p].
  DropOutcome a3At(String dragged, Offset p) {
    final layout = shownLayout();
    final card = layout.nodes[dragged];
    expect(card, isNotNull, reason: 'node $dragged is laid out');
    final shown = rig
        .viewport()!
        .toView(card!.rect)
        .shift(rig.viewRect.topLeft);
    final box = rig.rectOf(dragged);
    expect(shown.left, closeTo(box.left, 0.5), reason: 'rebuilt layout');
    expect(shown.top, closeTo(box.top, 0.5), reason: 'rebuilt layout');
    final ms = rig.ms();
    return dropOutcomeAt(
      layout,
      toMap(p),
      wi375Path(dragged),
      ms.viewState.forDocument(ms.doc),
    );
  }

  void expectA3(String dragged, Offset p, String words) => expect(
    a3At(dragged, p).label,
    words,
    reason: 'precondition: A3 gives "$words" at $p',
  );

  /// The middle of the gap between node boxes [above] and [below], at
  /// [below]'s centre x.
  Offset gapPoint(String above, String below) {
    final a = rig.rectOf(above);
    final b = rig.rectOf(below);
    return Offset(b.center.dx, (a.bottom + b.top) / 2);
  }

  /// Shows the map at [zoom] with node [key]'s card top-left at [at] in the
  /// map host's coordinates (a board position less the nav bar's 98).
  Future<void> place(String key, Offset at, {double zoom = 1}) async {
    final api = rig.viewportApi();
    final now = rig.viewport() ?? const MindMapViewport();
    api.set(MindMapViewport(offset: now.offset, zoom: zoom));
    await rig.settle();
    final shift = rig.viewRect.topLeft + at - rig.rectOf(key).topLeft;
    final vp = rig.viewport()!;
    api.set(MindMapViewport(offset: vp.offset + shift, zoom: zoom));
    await rig.settle();
    expect(
      rig.rectOf(key).topLeft - rig.viewRect.topLeft,
      offsetMoreOrLessEquals(at, epsilon: 0.5),
      reason: 'placed $key',
    );
  }

  /// Board P5's place: Pastéis de nata's card at (168, 411) at 100%.
  Future<void> placeP5() => place('2.0', const Offset(168, 411 - 98));

  /// A touch down at global [at], held [hold] on the app clock and the
  /// frame clock.
  Future<Wi375Pointer> longPress(
    Offset at, {
    Duration hold = const Duration(milliseconds: 500),
  }) async {
    final g = await tester.startGesture(at);
    await tester.pump();
    rig.clock.advance(hold);
    await tester.pump(hold);
    return Wi375Pointer(tester, g, at);
  }

  /// Long-presses node [key]'s card (at [at], its centre by default) and
  /// moves 12 pt down: the drag has started.
  Future<Wi375Pointer> pickUp(String key, {Offset? at}) async {
    final p = await longPress(at ?? rig.rectOf(key).center);
    await p.moveBy(const Offset(0, 6));
    await p.moveBy(const Offset(0, 6));
    return p;
  }
}

/// Pumps the phone map (iPhone, Reduce Motion on, instant reflow unless
/// told otherwise) laid out with the boards' text widths.
Future<Wi375Phone> pumpWi375Phone(
  WidgetTester tester, {
  MindMapViewState? viewState,
  bool realFonts = false,
  bool reduceMotion = true,
  MindMapAnimationConfig animation = MindMapAnimationConfig.instant,
  List<Override> overrides = const [],
}) async {
  final measurers = <Wi375CountingMeasurer>[];
  final rig = await pumpMobileMap(
    tester,
    viewState: viewState,
    realFonts: realFonts,
    reduceMotion: reduceMotion,
    animation: animation,
    overrides: [
      mobileMapMeasurerOverrideProvider.overrideWithValue((scaler) {
        final m = wi375BoardMeasurer(scaler);
        measurers.add(m);
        return m;
      }),
      ...overrides,
    ],
  );
  expect(rig.view, findsOneWidget, reason: 'the map shows');
  return Wi375Phone(rig, measurers);
}
