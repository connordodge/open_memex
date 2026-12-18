// WI #375 (C5, Spec #349 R61, R65, R70-R73, TD9; rulings D14, D16, D17,
// D18; pack design/348-mind-maps/packs/375.md): drag and drop on the phone
// map, through C2's pump, laid out with the boards' text widths.
//
// A long-press on a card (450 ms; the finger may drift 12 pt while waiting)
// then a move starts a drag, with a selectionClick haptic at pickup. Without
// the long-press, or from empty space, the move stays C2's pan. While
// dragging: the ghost and the pill (34 high, fixed 12 below the nav bar,
// centred), the sheet and the tab bar hidden (`mobileMapChromeHiddenProvider`,
// R61, R70), edge auto-scroll (56 pt band, 0 to 450 pt/s, app clock, no
// layout) and, below 100% zoom, the `zoomed out · 70%` caption (P5c). The
// words equal the desktop's (R71). A release on a valid outcome runs one
// command (1 PATCH, 1 undo step); off any target or on a system interruption
// nothing changes. Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_drag_rig.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

final _body = lisbonBody(ginjinha: false);

/// [_body] after Time Out Market moves into Where to stay.
final _timeOutIntoStay = _body
    .replaceFirst(
      '  - [ ] Book by Friday\n',
      '  - [ ] Book by Friday\n  - Time Out Market\n',
    )
    .replaceFirst(
      '    - Belém bakery\n  - Time Out Market\n',
      '    - Belém bakery\n',
    );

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

/// A point of the visible map where releasing a drag of [dragged] cancels.
Offset _cancelPoint(Wi375Phone phone, String dragged) {
  final area = phone.rig.viewRect.deflate(70);
  for (var y = area.bottom; y > area.top; y -= 12) {
    for (var x = area.left; x < area.right; x += 12) {
      final p = Offset(x, y);
      if (phone.a3At(dragged, p).label == wi375Cancel) return p;
    }
  }
  throw TestFailure('no cancel point for $dragged');
}

/// Moves [p] to a cancel point and releases there.
Future<void> _releaseOff(
  Wi375Phone phone,
  Wi375Pointer p,
  String dragged,
) async {
  await p.moveTo(_cancelPoint(phone, dragged));
  await p.up();
  await phone.rig.settle();
}

void main() {
  holdFontFetches();

  group('AC15 long-press drag', () {
    testWidgets(
      'phone long-press drag of Time Out Market onto Where to stay moves it with one save and brings the chrome back',
      (tester) async {
        final haptics = _recordHaptics(tester);
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        expect(rig.ms().selection, isNull);
        expect(phone.tabBar, findsOneWidget, reason: 'the tab bar shows');
        expect(rig.ms().canUndo, isFalse);

        final p = await phone.pickUp('2.1');
        expect(phone.ghost, findsOneWidget);
        expect(phone.pill, findsOneWidget);
        expect(haptics, [
          'HapticFeedbackType.selectionClick',
        ], reason: 'one light haptic at pickup');
        expect(rig.read(mobileMapChromeHiddenProvider), isTrue);
        expect(rig.sheet.hitTestable(), findsNothing);
        expect(phone.tabBar, findsNothing, reason: 'the tab bar hides');

        final target = rig.rectOf('1').center;
        phone.expectA3('2.1', target, wi375MoveInto);
        await p.moveTo(target);
        phone.expectPill(wi375MoveInto);
        await p.up();
        await rig.settle();

        expect(phone.dragShown, isFalse);
        expect(rig.read(mobileMapChromeHiddenProvider), isFalse);
        // The chrome comes back: the sheet for a selection, else the tab
        // bar (P2: the sheet replaces the tab bar).
        if (rig.ms().selection == null) {
          expect(phone.tabBar, findsOneWidget);
        } else {
          expect(rig.sheet.hitTestable(), findsOneWidget);
        }
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1), reason: '1 PATCH');
        expect(rig.patches().single['content_md'], _timeOutIntoStay);
        expect(rig.ms().canUndo, isTrue);
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');
        rig.map().undo();
        await rig.fireDebounce();
        expect(rig.patches().last['content_md'], _body);
        expect(rig.ms().canUndo, isFalse, reason: 'one undo step');
      },
      variant: _ios,
    );

    testWidgets(
      'phone the sheet hides while dragging and comes back after a cancel',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        await tapMapNode(tester, '2.0');
        expect(rig.sheet.hitTestable(), findsOneWidget);

        final p = await phone.pickUp('2.1');
        expect(phone.ghost, findsOneWidget);
        expect(rig.sheet.hitTestable(), findsNothing, reason: 'R61');
        await _releaseOff(phone, p, '2.1');

        expect(phone.dragShown, isFalse);
        expect(rig.read(mobileMapChromeHiddenProvider), isFalse);
        expect(rig.sheet.hitTestable(), findsOneWidget, reason: 'back');
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty, reason: 'a cancel saves nothing');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets('phone a system interruption cancels the drag', (tester) async {
      final phone = await pumpWi375Phone(tester);
      final rig = phone.rig;
      await phone.placeP5();
      final p = await phone.pickUp('2.1');
      await p.moveTo(rig.rectOf('1').center);
      phone.expectPill(wi375MoveInto);
      await p.gesture.cancel();
      await rig.settle();

      expect(phone.dragShown, isFalse);
      expect(rig.read(mobileMapChromeHiddenProvider), isFalse);
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      expect(rig.ms().doc.mainBranches[1].children, hasLength(2));
    }, variant: _ios);
  });

  group('AC16 pan stays pan', () {
    testWidgets(
      'phone a press and move on a card without the long-press pans the map and starts no drag',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final before = rig.viewport()!.offset;
        final g = await tester.startGesture(rig.rectOf('2.1').center);
        for (var i = 0; i < 6; i++) {
          await g.moveBy(const Offset(-10, 0));
          await tester.pump(const Duration(milliseconds: 16));
          expect(phone.dragShown, isFalse);
        }
        await g.up();
        await rig.settle();

        expect(rig.viewport()!.offset.dx, lessThan(before.dx - 30));
        expect(phone.dragShown, isFalse);
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);

        // The same card does drag after a long-press.
        final p = await phone.pickUp('2.1');
        expect(phone.ghost, findsOneWidget);
        await _releaseOff(phone, p, '2.1');
      },
      variant: _ios,
    );

    testWidgets('phone a long-press on empty space starts no drag', (
      tester,
    ) async {
      final phone = await pumpWi375Phone(tester);
      final rig = phone.rig;
      await phone.placeP5();
      final empty = rig.emptyPoint(min: 40, inset: 70);
      final p = await phone.longPress(
        empty,
        hold: const Duration(milliseconds: 700),
      );
      await p.moveTo(empty + const Offset(-40, -30));
      expect(phone.dragShown, isFalse);
      await p.up();
      await rig.settle();
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      expect(rig.read(mobileMapChromeHiddenProvider), isFalse);

      // A long-press on a card does.
      final q = await phone.pickUp('2.1');
      expect(phone.ghost, findsOneWidget);
      await _releaseOff(phone, q, '2.1');
    }, variant: _ios);

    testWidgets(
      'phone a hold shorter than 450 ms then a move pans and starts no drag',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final before = rig.viewport()!.offset;
        final p = await phone.longPress(
          rig.rectOf('2.1').center,
          hold: const Duration(milliseconds: 440),
        );
        await p.moveTo(p.at + const Offset(-60, 0), steps: 6);
        expect(phone.dragShown, isFalse);
        await p.up();
        await rig.settle();
        expect(rig.viewport()!.offset.dx, lessThan(before.dx - 20));
      },
      variant: _ios,
    );

    testWidgets('phone a hold of exactly 450 ms then a move starts a drag', (
      tester,
    ) async {
      final phone = await pumpWi375Phone(tester);
      final rig = phone.rig;
      await phone.placeP5();
      final p = await phone.longPress(
        rig.rectOf('2.1').center,
        hold: wi375LongPress,
      );
      await p.moveBy(const Offset(0, 8));
      await p.moveBy(const Offset(0, 8));
      expect(phone.ghost, findsOneWidget);
      await _releaseOff(phone, p, '2.1');
    }, variant: _ios);

    for (final (name, drift, drags) in [
      ('phone a drift of 12 pt while waiting still starts a drag', 12.0, true),
      ('phone a drift of 13 pt while waiting pans instead', 13.0, false),
    ]) {
      testWidgets(name, (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final g = await tester.startGesture(rig.rectOf('2.1').center);
        await tester.pump();
        rig.clock.advance(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));
        await g.moveBy(Offset(drift, 0));
        await tester.pump();
        rig.clock.advance(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await g.moveBy(const Offset(0, 10));
        await tester.pump();
        await g.moveBy(const Offset(0, 10));
        await tester.pump();
        expect(phone.ghost, drags ? findsOneWidget : findsNothing);
        await g.cancel();
        await rig.settle();
      }, variant: _ios);
    }
  });

  group('AC12 phone auto-scroll', () {
    testWidgets(
      'phone holding the finger in the edge band scrolls the map toward that edge without layout',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final calls = phone.measureCalls;
        expect(calls, greaterThan(0), reason: 'the view measured with it');

        final p = await phone.pickUp('2.1');
        final area = rig.viewRect;
        // 28 pt inside the bottom edge: halfway into the 56 pt band, so
        // 225 pt/s (pack 375: linear 0 to 450).
        await p.moveTo(Offset(area.center.dx, area.bottom - 28));
        final start = rig.viewport()!.offset;
        final ys = <double>[start.dy];
        for (var i = 0; i < 10; i++) {
          rig.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
          ys.add(rig.viewport()!.offset.dy);
          expect(rig.viewport()!.offset.dx, closeTo(start.dx, 0.01));
        }
        for (var i = 1; i < ys.length; i++) {
          expect(ys[i], lessThanOrEqualTo(ys[i - 1]), reason: 'monotonic');
        }
        expect(start.dy - ys.last, closeTo(112.5, 30));

        await p.moveTo(area.center);
        final stopped = rig.viewport()!.offset;
        for (var i = 0; i < 6; i++) {
          rig.clock.advance(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(rig.viewport()!.offset, stopped, reason: 'out of the band');
        expect(phone.measureCalls, calls, reason: 'no layout (TD9)');
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );
  });

  group('AC13 phone press owners', () {
    testWidgets(
      'phone a long-press on a task box or a link chip starts no drag',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final book = rig.rectOf('1.1');
        final stays = rig.rectOf('1.0');
        for (final (what, at) in [
          ('task box', Offset(book.left + 13 + 7.5, book.center.dy)),
          ('link chip', Offset(stays.left + 13 + 20, stays.center.dy)),
        ]) {
          final p = await phone.longPress(
            at,
            hold: const Duration(milliseconds: 700),
          );
          await p.moveTo(at + const Offset(30, 40));
          expect(phone.dragShown, isFalse, reason: 'the $what owns its press');
          await p.gesture.cancel();
          await rig.settle();
        }
        expect(rig.ms().undoLabel ?? '', isNot(startsWith('Move')));

        // The card's body does drag.
        final p = await phone.pickUp(
          '1.1',
          at: Offset(book.right - 8, book.center.dy),
        );
        expect(phone.ghost, findsOneWidget);
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );
  });

  group('AC17 phone words', () {
    testWidgets(
      'phone pill words for move into between side refused and cancel equal the desktop words',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;

        Future<void> hover(
          String key,
          Offset Function() to,
          String words,
        ) async {
          final p = await phone.pickUp(key);
          final target = to();
          phone.expectA3(key, target, words);
          await p.moveTo(target);
          phone.expectPill(words);
          await _releaseOff(phone, p, key);
        }

        // P5: Time Out Market over Where to stay.
        await phone.placeP5();
        await hover('2.1', () => rig.rectOf('1').center, wi375MoveInto);
        // P5b: Miradouros between Tram 28 and Belém Tower.
        await phone.place('3', const Offset(326.39, 360 - 98));
        await hover('3.2', () => phone.gapPoint('3.0', '3.1'), wi375Between);
        // P5d: Eat & drink over Pastéis de nata, inside its own branch.
        await phone.place('2.0', const Offset(168, 291 - 98));
        await hover('2', () => rig.rectOf('2.0').center, wi375Refused);
        // P5e: Time Out Market over empty space.
        await phone.place('2.0', const Offset(168, 261 - 98));
        await hover(
          '2.1',
          () => rig.viewRect.topLeft + const Offset(213, 648 - 98),
          wi375Cancel,
        );
        // P5c: every main branch folded, 70%: Day trips across the centre.
        rig.map().run(const FoldSiblings([0]));
        await rig.settle();
        await phone.place('c', const Offset(86.73, 341.1 - 98), zoom: 0.7);
        final dayTrips = rig.rectOf('4');
        await hover(
          '4',
          () => rig.viewRect.topLeft + const Offset(334, 467 - 98),
          wi375ToRight,
        );
        expect(dayTrips.right, lessThan(rig.rectOf('c').left));
      },
      variant: _ios,
    );
  });

  group('pill, caption and refusal', () {
    testWidgets(
      'phone the pill sits 12 below the nav bar centred on the screen',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        final p = await phone.pickUp('2.1');
        await p.moveTo(rig.rectOf('1').center);
        final pill = tester.getRect(phone.pill);
        final area = rig.viewRect;
        expect(pill.height, closeTo(34, 0.5));
        expect(pill.top, closeTo(area.top + 12, 1));
        expect(pill.center.dx, closeTo(area.center.dx, 1));
        // It stays put wherever the finger goes.
        await p.moveTo(phone.gapPoint('2.0', '2.1'));
        final moved = tester.getRect(phone.pill);
        expect(moved.top, closeTo(area.top + 12, 1));
        expect(moved.center.dx, closeTo(area.center.dx, 1));
        await _releaseOff(phone, p, '2.1');
      },
      variant: _ios,
    );

    testWidgets(
      'phone the zoomed out caption shows only below 100 percent while dragging',
      (tester) async {
        final phone = await pumpWi375Phone(
          tester,
          viewState: const MindMapViewState(
            collapsed: [
              ['Getting there'],
              ['Where to stay'],
              ['Eat & drink'],
              ['See'],
              ['Day trips'],
            ],
          ),
        );
        final rig = phone.rig;
        bool caption() =>
            rig.textsUnder(rig.view).any((t) => t.contains('zoomed out'));

        await phone.place('c', const Offset(86.73, 341.1 - 98), zoom: 0.7);
        expect(caption(), isFalse, reason: 'not while no drag runs');
        var p = await phone.pickUp('2');
        expect(phone.ghost, findsOneWidget);
        expect(
          rig.textsUnder(rig.view),
          contains('zoomed out · 70%'),
          reason: 'P5c',
        );
        await p.gesture.cancel();
        await rig.settle();
        expect(caption(), isFalse);

        await phone.place('c', const Offset(86.73, 341.1 - 98));
        expect(rig.viewport()!.zoom, 1.0);
        p = await phone.pickUp('2');
        expect(phone.ghost, findsOneWidget);
        expect(caption(), isFalse, reason: 'at 100%');
        await p.gesture.cancel();
        await rig.settle();
      },
      variant: _ios,
    );

    testWidgets(
      'phone the refusal pill has the danger border and the release changes nothing',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.place('2.0', const Offset(168, 291 - 98));
        final p = await phone.pickUp('2');
        await p.moveTo(rig.rectOf('1').center);
        final calm = tester.getRect(phone.pill);
        final calmEdge = (await rig.pixels(
          Rect.fromLTWH(
            calm.center.dx.floorToDouble(),
            calm.top.roundToDouble(),
            1,
            1,
          ),
        ));
        expect(calmEdge[0] - calmEdge[1], lessThan(8), reason: 'line3');

        final pastries = rig.rectOf('2.0').center;
        phone.expectA3('2', pastries, wi375Refused);
        await p.moveTo(pastries);
        phone.expectPill(wi375Refused);
        final red = tester.getRect(phone.pill);
        final redEdge = await rig.pixels(
          Rect.fromLTWH(
            red.center.dx.floorToDouble(),
            red.top.roundToDouble(),
            1,
            1,
          ),
        );
        expect(
          redEdge[0] - redEdge[1],
          greaterThan(12),
          reason: 'dangerLine: $redEdge',
        );
        await p.up();
        await rig.settle();
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
        expect(rig.ms().canUndo, isFalse);
        expect(rig.editorState.contentMd, _body);
      },
      variant: _ios,
    );
  });

  group('viewport seam', () {
    testWidgets('phone the drag reads the map viewport provider', (
      tester,
    ) async {
      final phone = await pumpWi375Phone(tester);
      final rig = phone.rig;
      await phone.placeP5();
      final vp = rig.viewport()!;
      rig.viewportApi().set(
        MindMapViewport(offset: vp.offset + const Offset(20, 10), zoom: 1),
      );
      await rig.settle();
      final p = await phone.pickUp('2.1');
      final target = rig.rectOf('1').center;
      phone.expectA3('2.1', target, wi375MoveInto);
      await p.moveTo(target);
      phone.expectPill(wi375MoveInto);
      await p.gesture.cancel();
      await rig.settle();
    }, variant: _ios);
  });
}
