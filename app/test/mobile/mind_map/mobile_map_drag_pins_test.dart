// WI #375 (C5, Spec #349 R65, R70-R73, TD9; rulings D14, D16, D17, D18;
// pack design/348-mind-maps/packs/375.md; review r1 F1-F4): the contracts of
// the phone drag that the other drag files leave to the goldens or to the
// happy path.
//
// - A body that changes under the long-press wait or under the drag cancels
//   it: the dragged index path may name another node now (F1/F3).
// - The layer hits the cards of the layout the controller's document has, not
//   the one still reflowing from the last change (F3, the phone mount).
// - The layer measures with the host's measurer: a press counts, a drag runs
//   no measure (F2, TD9).
// - The target marks are probed as pixels: the slot bar and the move-into
//   ring are far under the goldens' bound (F4).
//
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_drag_pixels.dart';
import '../../support/mobile_map_drag_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The texts of the children of the node at [path] in the map shown.
List<String> _childTexts(Wi375Phone phone, List<int> path) {
  var node = phone.rig.ms().doc.central;
  for (final i in path) {
    node = node.children[i];
  }
  return [for (final c in node.children) c.text];
}

/// Records the platform haptics.
List<String> _recordHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add('${call.arguments}');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

/// The ghost, the pill and the touch point at [finger], a little grown.
List<Rect> _overlays(Wi375Phone phone, Offset finger) => [
  for (final f in [phone.ghost, phone.pill])
    if (f.evaluate().isNotEmpty) phone.tester.getRect(f).inflate(3),
  Rect.fromCenter(center: finger, width: 46, height: 46).inflate(3),
];

void main() {
  holdFontFetches();

  group('review r1 F1 F3: a body that changes under the drag cancels it', () {
    testWidgets(
      'phone a change of the map body mid drag cancels the drag and the release commits nothing',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final stay = _childTexts(phone, const [1]);
        final p = await phone.pickUp('2.1');
        await p.moveTo(rig.rectOf('1').center);
        phone.expectPill(wi375MoveInto);
        expect(rig.read(mobileMapChromeHiddenProvider), isTrue);

        // Swap Eat & drink's two children: 2.1 names Pastéis de nata now.
        rig.map().run(const MoveUp([2, 1]));
        await rig.settle();
        expect(phone.dragShown, isFalse, reason: 'the drag is cancelled');
        expect(
          rig.read(mobileMapChromeHiddenProvider),
          isFalse,
          reason: 'the chrome comes back',
        );

        await p.moveTo(rig.rectOf('1').center);
        expect(phone.dragShown, isFalse, reason: 'nothing comes back');
        await p.up();
        await rig.settle();
        await rig.fireDebounce();

        expect(_childTexts(phone, const [1]), stay, reason: 'nothing moved');
        expect(_childTexts(phone, const [2]), [
          'Time Out Market',
          'Pastéis de nata',
        ]);
        expect(rig.patches(), hasLength(1), reason: 'only the swap saved');
      },
      variant: _ios,
    );

    testWidgets(
      'phone a change of the map body during the long-press wait abandons the press',
      (tester) async {
        final haptics = _recordHaptics(tester);
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final stay = _childTexts(phone, const [1]);
        final at = rig.rectOf('2.1').center;
        final g = await tester.startGesture(at);
        await tester.pump();
        rig.map().run(const MoveUp([2, 1]));
        await tester.pump();

        rig.clock.advance(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        final p = Wi375Pointer(tester, g, at);
        expect(phone.dragShown, isFalse, reason: 'the wait ended in no pickup');
        expect(haptics, isEmpty, reason: 'no pickup haptic');
        expect(rig.read(mobileMapChromeHiddenProvider), isFalse);
        await p.moveBy(const Offset(0, 6));
        await p.moveBy(const Offset(0, 6));
        expect(phone.dragShown, isFalse);
        await p.moveTo(rig.rectOf('1').center);
        await p.up();
        await rig.settle();
        await rig.fireDebounce();

        expect(_childTexts(phone, const [1]), stay, reason: 'nothing moved');
        expect(rig.patches(), hasLength(1), reason: 'only the swap saved');
      },
      variant: _ios,
    );
  });

  group('review r1 F3: the layer hits the layout of the document', () {
    testWidgets(
      'phone a long-press during a reflow picks the card up where the reflow ends',
      (tester) async {
        final phone = await pumpWi375Phone(
          tester,
          reduceMotion: false,
          animation: const MindMapAnimationConfig(),
        );
        final rig = phone.rig;
        await phone.placeP5();
        final p = await phone.pickUp('2.1');
        await p.moveTo(rig.rectOf('1').center);
        phone.expectPill(wi375MoveInto);
        await p.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');

        // Time Out Market is Where to stay's last child (1.2) at the end of
        // the reflow: press where that card will be.
        final end = phone.shownLayout().nodes['1.2'];
        expect(end?.node.text, 'Time Out Market');
        final at = rig
            .viewport()!
            .toView(end!.rect)
            .shift(rig.viewRect.topLeft)
            .center;
        expect(
          (rig.rectOf('1.2').center - at).distance,
          greaterThan(3),
          reason: 'precondition: the map is still reflowing',
        );

        final q = await phone.longPress(at);
        await q.moveBy(const Offset(0, 6));
        await q.moveBy(const Offset(0, 6));
        expect(phone.ghost, findsOneWidget, reason: 'a drag started');
        expect(
          rig.textsUnder(phone.ghost).join().replaceAll(RegExp(r'\s'), ''),
          'TimeOutMarket',
          reason: 'of the card the document has there',
        );
        await q.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );
  });

  group('review r1 F2 TD9: the layer measures with the host measurer', () {
    testWidgets(
      'phone a press on a card with a link measures with the host measurer and a drag then runs no measure',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.place('1.0', const Offset(120, 300));
        final area = rig.viewRect;

        // 1.0 holds a link chip: the press looks for it with the measurer.
        final card = rig.rectOf('1.0');
        final at = Offset(card.left + 4, card.center.dy);
        final before = phone.measureCalls;
        final g = await tester.startGesture(at);
        await tester.pump();
        expect(
          phone.measureCalls,
          greaterThan(before),
          reason: 'the chip lookup used the host measurer',
        );
        rig.clock.advance(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        final p = Wi375Pointer(tester, g, at);
        await p.moveBy(const Offset(0, 6));
        await p.moveBy(const Offset(0, 6));
        expect(phone.ghost, findsOneWidget, reason: 'the drag runs');

        final calls = phone.measureCalls;
        for (final to in [
          rig.rectOf('1').center,
          phone.gapPoint('3.0', '3.1'),
          Offset(area.center.dx, area.bottom - 20),
        ]) {
          await p.moveTo(to);
        }
        for (var i = 0; i < 4; i++) {
          rig.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(phone.measureCalls, calls, reason: 'no measure on hover/scroll');
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );
  });

  group('review r1 F4: the target marks are drawn', () {
    testWidgets(
      'phone a between slot draws the accent bar at its slot and nowhere else',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.place('3', const Offset(326.39, 360 - 98));
        final slot = phone.gapPoint('3.0', '3.1');
        final outcome = phone.a3At('3.2', slot);
        expect(outcome, isA<DropBetween>());
        final shown = rig
            .viewport()!
            .toView((outcome as DropBetween).slotRect)
            .shift(rig.viewRect.topLeft);
        // Phone: the slot's width, no extra 24 (board P5b: 106).
        final x0 = shown.left;
        final x1 = shown.right;
        final y = shown.center.dy;

        // Grabbed at its top the ghost hangs below the finger; the finger a
        // little below the bar (still its slot) leaves the bar in view
        // outside the 46 pt touch point.
        final finger = slot + const Offset(0, 10);
        phone.expectA3('3.2', finger, outcome.label);
        final grab = rig.rectOf('3.2');
        final p = await phone.pickUp(
          '3.2',
          at: Offset(grab.right - 6, grab.top + 3),
        );
        await p.moveTo(finger);
        phone.expectPill(outcome.label);
        final overlays = _overlays(phone, p.at);

        final on = await wi375Ink(tester, [
          wi375Strip(x0 + 12, x1 - 12, y),
        ], overlays);
        expect(on.$1, greaterThan(8), reason: 'enough of the bar is in view');
        expect(on.$2 / on.$1, greaterThan(0.9), reason: 'the bar is accent');

        for (final dy in [-7.0, 7.0, -16.0, 16.0]) {
          final off = await wi375Ink(tester, [
            wi375Strip(x0 + 12, x1 - 12, y + dy, rows: 1),
          ], overlays);
          expect(
            off.$2,
            lessThanOrEqualTo(off.$1 ~/ 10),
            reason: 'no bar ${dy}pt off the slot',
          );
        }
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );

    testWidgets(
      'phone a move into draws the dashed accent ring 5 pt outside the target and not further out',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final target = rig.rectOf('1');
        final p = await phone.pickUp('2.1');
        await p.moveTo(target.center);
        phone.expectPill(wi375MoveInto);
        final overlays = _overlays(phone, p.at);

        Rect row(double out) => wi375Strip(
          target.left + 22,
          target.right - 22,
          target.top - 5.5 + out,
          rows: 2,
        );
        final on = await wi375Ink(tester, [row(0)], overlays);
        expect(on.$1, greaterThan(10), reason: 'enough of the ring is in view');
        expect(
          on.$2 / on.$1,
          allOf(greaterThan(0.25), lessThan(0.9)),
          reason: 'dashed: ${on.$2} of ${on.$1} columns',
        );
        final off = await wi375Ink(tester, [row(-12)], overlays);
        expect(
          off.$2,
          lessThanOrEqualTo(off.$1 ~/ 10),
          reason: 'no ring 12 pt further out',
        );
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );
  });
}
