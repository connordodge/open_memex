// WI #375 AC20 (Spec #349; design pack design/348-mind-maps/packs/375.md):
// goldens of the phone map mid-drag for boards P5 (move into), P5b
// (between), P5c (switch side at 70%), P5d (refused) and P5e (release to
// cancel), at the iPhone size in the fonts and Lucide icons the app ships.
//
// The cards take the boards' text widths at the real heights through
// `mobileMapMeasurerOverrideProvider` (ruling L-C2-Q2, A3 AC23's
// precedent), and each scene is placed as its board draws it: the named
// card's slot where the board puts it, the finger at the centre of the
// board's 46x46 touch point. The whole screen under the status bar must
// stay within pack 357's 3% (a pixel differs when a channel differs by more
// than 24/255), with the ghost, its `0 14 30` shadow and the touch point
// masked at the board's place and the app's (the ghost's text is the shipped
// font, not the board's; L-C5-Q3). The pill, the marks, the dimmed branch, the hidden chrome and
// the P5c caption are compared. Each prints a `WI375 mismatch` line for the
// PR body and pins the app's rendering with `matchesGoldenFile` (write them
// with `flutter test --update-goldens
// test/mobile/mind_map/mobile_map_drag_golden_test.dart`; 0.5% across
// machines).
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';

import '../../support/mobile_map_drag_rig.dart';
import '../../support/wi375_board.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The whole screen under the status bar.
const _screen = Rect.fromLTWH(0, 54, 390, 790);

/// Every main branch folded (board P5c).
const _allFolded = MindMapViewState(
  collapsed: [
    ['Getting there'],
    ['Where to stay'],
    ['Eat & drink'],
    ['See'],
    ['Day trips'],
  ],
);

/// The rect the ghost's shadow (`0 14 30`, pack 375) covers around [r].
Rect _ghostMask(Rect r) =>
    Rect.fromLTRB(r.left - 30, r.top - 16, r.right + 30, r.bottom + 44);

/// One board's scene: which card goes where, which card is dragged, and
/// where the board draws the ghost and the touch point (screen points).
class _Scene {
  const _Scene({
    required this.board,
    required this.golden,
    required this.placeKey,
    required this.placeAt,
    required this.dragged,
    required this.ghost,
    required this.touch,
    required this.words,
    this.zoom = 1,
    this.viewState,
    this.target,
  });

  final String board;
  final String golden;
  final String placeKey;
  final Offset placeAt;
  final String dragged;
  final Rect ghost;
  final Offset touch;
  final String words;
  final double zoom;
  final MindMapViewState? viewState;

  /// Where the finger goes when the board's touch point is not over the
  /// target the board names (A3 decides by the finger); null: the touch
  /// point's centre.
  final Offset Function(Wi375Phone phone)? target;

  Offset get finger => touch + const Offset(23, 23);
  Rect get touchRect => touch & const Size(46, 46);
}

Offset _overWhereToStay(Wi375Phone phone) => phone.rig.rectOf('1').center;

Offset _betweenTramAndTower(Wi375Phone phone) => phone.gapPoint('3.0', '3.1');

const _scenes = [
  _Scene(
    board: 'P5-drag-move-into',
    golden: 'goldens/mobile_map_drag_p5.png',
    placeKey: '2.0',
    placeAt: Offset(168, 411),
    dragged: '2.1',
    ghost: Rect.fromLTWH(74, 368, 126.66, 36),
    touch: Offset(114, 374),
    words: wi375MoveInto,
    target: _overWhereToStay,
  ),
  _Scene(
    board: 'P5b-drag-reorder',
    golden: 'goldens/mobile_map_drag_p5b.png',
    placeKey: '3',
    placeAt: Offset(326.39, 360),
    dragged: '3.2',
    ghost: Rect.fromLTWH(195, 392, 126.64, 36),
    touch: Offset(245, 396),
    words: wi375Between,
    target: _betweenTramAndTower,
  ),
  _Scene(
    board: 'P5c-drag-switch-side',
    golden: 'goldens/mobile_map_drag_p5c.png',
    placeKey: 'c',
    placeAt: Offset(86.73, 341.1),
    dragged: '4',
    ghost: Rect.fromLTWH(249, 442, 111.58, 36),
    touch: Offset(311, 444),
    words: wi375ToRight,
    zoom: 0.7,
    viewState: _allFolded,
  ),
  _Scene(
    board: 'P5d-drag-refused',
    golden: 'goldens/mobile_map_drag_p5d.png',
    placeKey: '2.0',
    placeAt: Offset(168, 291),
    dragged: '2',
    ghost: Rect.fromLTWH(188, 339, 122.45, 36),
    touch: Offset(228, 345),
    words: wi375Refused,
  ),
  _Scene(
    board: 'P5e-drag-release-to-cancel',
    golden: 'goldens/mobile_map_drag_p5e.png',
    placeKey: '2.0',
    placeAt: Offset(168, 261),
    dragged: '2.1',
    ghost: Rect.fromLTWH(150, 620, 126.66, 36),
    touch: Offset(190, 626),
    words: wi375Cancel,
  ),
];

void main() {
  wi375UseTolerantGoldens('mobile_map_drag_golden_test.dart');

  for (final (name, index) in [
    (
      'the P5 move into drag matches its golden and board P5 within 3 percent',
      0,
    ),
    (
      'the P5b between drag matches its golden and board P5b within 3 percent',
      1,
    ),
    (
      'the P5c switch side drag matches its golden and board P5c within 3 percent',
      2,
    ),
    (
      'the P5d refused drag matches its golden and board P5d within 3 percent',
      3,
    ),
    (
      'the P5e cancel drag matches its golden and board P5e within 3 percent',
      4,
    ),
  ]) {
    testWidgets(name, (tester) async {
      final s = _scenes[index];
      final phone = await pumpWi375Phone(
        tester,
        realFonts: true,
        viewState: s.viewState,
      );
      final rig = phone.rig;
      final top = rig.viewRect.topLeft - const Offset(0, 98);
      expect(rig.viewRect.top, closeTo(98, 0.5), reason: 'under the nav bar');
      await phone.place(
        s.placeKey,
        s.placeAt - const Offset(0, 98),
        zoom: s.zoom,
      );

      // Pick the card up where the board's grab offset puts the finger.
      final card = rig.rectOf(s.dragged);
      final grab = s.finger - s.ghost.topLeft;
      final pick =
          card.topLeft +
          Offset(
            math.max(6, math.min(grab.dx * s.zoom, card.width - 6)),
            math.max(4, math.min(grab.dy * s.zoom, card.height - 4)),
          );
      final p = await phone.pickUp(
        s.dragged,
        at: Offset(math.max(pick.dx, 6), pick.dy),
      );
      final finger = s.target?.call(phone) ?? s.finger + top;
      phone.expectA3(s.dragged, finger, s.words);
      await p.moveTo(finger);
      await rig.settle();

      expect(phone.ghost, findsOneWidget);
      phone.expectPill(s.words);
      expect(tester.getRect(phone.pill).height, closeTo(34, 0.5));
      expect(rig.read(mobileMapChromeHiddenProvider), isTrue);

      final ghost = tester.getRect(phone.ghost).shift(-top);
      final masks = [
        _ghostMask(s.ghost),
        s.touchRect.inflate(4),
        _ghostMask(ghost),
        Rect.fromCenter(center: finger - top, width: 46, height: 46).inflate(4),
      ].map((r) => r.shift(-_screen.topLeft)).toList();
      final miss = await wi375Mismatch(
        tester,
        label: s.board,
        board: s.board,
        region: _screen,
        app: _screen.shift(top),
        pixels: rig.pixels,
        masks: masks,
      );
      expect(miss, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
      await expectLater(find.byType(MaterialApp), matchesGoldenFile(s.golden));
      await p.gesture.cancel();
      await rig.settle();
    }, variant: _ios);
  }
}
