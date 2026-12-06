// WI #376 (C6, Spec #349 R40-R42; rulings D3, D11, D14, D16, D18; design
// pack design/348-mind-maps/packs/376.md "Phone"; lead rulings L-C6-1,
// L-C6-2): Find in map on the phone and the iPad, through C2's pump
// (`mobile_map_pump.dart`).
//
// The same Find bar and Keys as the desktop (`mind-map-find-bar`, `-field`,
// `-counter`, `-previous`, `-next`, `-close`), opened by the find state's
// `open()` (what #374's `Find in map` row calls), under the nav bar. The
// soft keyboard's return key is Next; ⌘F, ⌘G and ⇧⌘G work on an iPad's
// hardware keyboard through the phone map's own `Shortcuts`, once per key
// down. Match styles are asserted through the painter's inputs (L-C6-1).
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`):
// Belém bakery 2.0.1, Belém Tower 3.1, Miradouros 3.2 folded with Graça
// 3.2.0. Invented note text only.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

Finder _key(String key) => find.byKey(Key(key));

Finder get _bar => _key('mind-map-find-bar');
Finder get _counterBox => _key('mind-map-find-counter');

/// The Find field's EditableText.
Finder get _field => find.descendant(
  of: _key('mind-map-find-field'),
  matching: find.byType(EditableText),
  matchRoot: true,
);

bool _fieldFocused(WidgetTester tester) {
  expect(_field, findsOneWidget, reason: 'the Find field shows');
  return tester.widget<EditableText>(_field).focusNode.hasFocus;
}

/// The counter as drawn (`1 of 2`, `None`); empty when nothing is drawn.
String _counter() {
  if (_counterBox.evaluate().isEmpty) return '';
  return [
    for (final e
        in find
            .descendant(
              of: _counterBox,
              matching: find.byType(RichText),
              matchRoot: true,
            )
            .evaluate())
      (e.widget as RichText).text.toPlainText(),
  ].join().trim();
}

/// Calls the find state's `open()` for the map, as #374's row does.
Future<void> _open(MobileMapRig rig) async {
  rig.read(mindMapFindStateProvider(mobileMapId).notifier).open();
  await rig.settle();
  expect(_bar, findsOneWidget, reason: 'the Find bar opened');
}

Future<void> _type(MobileMapRig rig, String text) async {
  expect(_field, findsOneWidget, reason: 'the Find field shows');
  await rig.tester.enterText(_field, text);
  await rig.settle();
}

/// The soft keyboard's return key (Next).
Future<void> _return(MobileMapRig rig) async {
  await rig.tester.testTextInput.receiveAction(TextInputAction.next);
  await rig.settle();
}

/// The decorations the phone map hands its painter (lead ruling L-C6-1).
MindMapDecorations _decorations(MobileMapRig rig) {
  final found = <MindMapDecorations>[];
  for (final e
      in find
          .descendant(of: rig.view, matching: find.byType(CustomPaint))
          .evaluate()) {
    final painter = (e.widget as CustomPaint).painter;
    if (painter == null) continue;
    try {
      final d = (painter as dynamic).decorations;
      if (d is MindMapDecorations) found.add(d);
    } on NoSuchMethodError {
      // Another painter: not the map's.
    }
  }
  expect(found, hasLength(1), reason: 'one map painter');
  return found.single;
}

/// ⌘[key] (⇧⌘ with [shift]) on a hardware keyboard.
Future<void> _cmd(
  MobileMapRig rig,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  final tester = rig.tester;
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await rig.settle();
}

void main() {
  holdFontFetches();

  group('AC14 the phone Find bar', () {
    testWidgets(
      'calling open shows the Find bar over the map with the field focused',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(rig.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'the bar starts closed');

        await _open(rig);

        expect(_bar.hitTestable(), findsOneWidget);
        expect(_fieldFocused(tester), isTrue);
        expectInsideRect(rig.viewRect, tester.getRect(_bar));
        expect(rig.view, findsOneWidget, reason: 'over the map, not instead');
      },
      variant: _ios,
    );

    testWidgets(
      'the bar sits 8 under the nav bar 12 from each side and is 44 tall',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        final bar = tester.getRect(_bar);
        final view = rig.viewRect;
        expect(bar.top - view.top, closeTo(8, 0.5));
        expect(bar.left - view.left, closeTo(12, 0.5));
        expect(view.right - bar.right, closeTo(12, 0.5));
        expect(bar.width, closeTo(366, 0.5), reason: 'iPhone 390 less 24');
        expect(bar.height, closeTo(44, 0.5));
        for (final key in [
          'mind-map-find-previous',
          'mind-map-find-next',
          'mind-map-find-close',
        ]) {
          final r = tester.getRect(_key(key));
          expect(r.center.dy, closeTo(bar.center.dy, 0.5), reason: key);
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the soft keyboard Return key is Next and steps forward keeping the field focused',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        expect(
          tester.widget<EditableText>(_field).textInputAction,
          TextInputAction.next,
        );
        await _type(rig, 'belém');
        expect(_counter(), '1 of 2');

        await _return(rig);
        expect(_counter(), '2 of 2');
        expect(_fieldFocused(tester), isTrue, reason: 'the keyboard stays');
        await _return(rig);
        expect(_counter(), '1 of 2', reason: 'Return wraps from the last');
        expect(_fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets('the previous and next buttons step and wrap', (tester) async {
      final rig = await pumpMobileMap(tester);
      await _open(rig);
      await _type(rig, 'belém');

      await rig.tapKey('mind-map-find-next');
      expect(_counter(), '2 of 2');
      await rig.tapKey('mind-map-find-next');
      expect(_counter(), '1 of 2');
      await rig.tapKey('mind-map-find-previous');
      expect(_counter(), '2 of 2');
      await rig.tapKey('mind-map-find-previous');
      expect(_counter(), '1 of 2');
    }, variant: _ios);

    testWidgets('the next button takes a tap 6 px outside its 32 px box', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await _open(rig);
      await _type(rig, 'belém');
      final next = tester.getRect(_key('mind-map-find-next'));

      // Under the button, 22 from its centre: inside the 44 x 44 hit area.
      await tester.tapAt(next.center + const Offset(0, 19));
      await rig.settle();
      expect(_counter(), '2 of 2');
    }, variant: _ios);

    testWidgets(
      'the close button closes the bar and folds a branch opened for find again',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(mapNode('3.2.0'), findsNothing, reason: 'Graça starts folded');
        await _open(rig);
        await _type(rig, 'graça');
        expect(_counter(), '1 of 1');
        expect(mapNode('3.2.0'), findsOneWidget, reason: 'opened for find');

        // The hint sits under the bar (the keyboard would cover a bottom one).
        final hint = _key('mind-map-find-hint');
        expect(hint, findsOneWidget);
        final bar = tester.getRect(_bar);
        expect(tester.getRect(hint).top, greaterThanOrEqualTo(bar.bottom));
        expect(tester.getRect(hint).left - rig.viewRect.left, closeTo(14, 1.5));

        await rig.tapKey('mind-map-find-close');
        expect(_bar, findsNothing);
        expect(mapNode('3.2.0'), findsNothing, reason: 'the fold is back');
        expect(hint, findsNothing);
        expect(rig.ms().viewState.collapsed, [
          ['See', 'Miradouros'],
        ]);
      },
      variant: _ios,
    );

    testWidgets('tapping the map closes the bar', (tester) async {
      final rig = await pumpMobileMap(tester);
      await _open(rig);
      await _type(rig, 'belém');

      await tester.tapAt(rig.emptyPoint(min: 40, inset: 70));
      await rig.settle();

      expect(_bar, findsNothing);
    }, variant: _ios);

    testWidgets(
      'the selection sheet hides while the field has focus and the selection is kept',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        expect(rig.sheet, findsOneWidget);

        await _open(rig);
        expect(_fieldFocused(tester), isTrue);
        expect(rig.sheet, findsNothing, reason: 'hidden while typing');
        await _type(rig, 'belém');
        await _return(rig);
        expect(rig.ms().selection, [2, 0], reason: 'Find never selects');

        await rig.tapKey('mind-map-find-close');
        expect(rig.sheet, findsOneWidget, reason: 'back once Find closes');
        expect(rig.ms().selection, [2, 0]);
      },
      variant: _ios,
    );
  });

  group('AC6 phone centring', () {
    testWidgets(
      'on the phone the current match is centred between the bar and the keyboard',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        final dpr = tester.view.devicePixelRatio;
        const keyboard = 300.0;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard * dpr);
        addTearDown(tester.view.resetViewInsets);
        await rig.settle();
        await _type(rig, 'belém');

        await _return(rig);
        expect(_counter(), '2 of 2');

        final screen = tester.view.physicalSize.height / dpr;
        final view = rig.viewRect;
        final visible = Rect.fromLTRB(
          view.left,
          tester.getRect(_bar).bottom,
          view.right,
          math.min(view.bottom, screen - keyboard),
        );
        final card = rig.rectOf('3.1').center;
        expect(card.dx, closeTo(visible.center.dx, 1));
        expect(card.dy, closeTo(visible.center.dy, 1));
      },
      variant: _ios,
    );
  });

  group('AC8 phone find unfold', () {
    testWidgets(
      'open step and close over a folded match on the phone send no PATCH and keep the map state',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final mindMap = rig.editorState.mindMap;
        final canUndo = rig.ms().canUndo;

        await _open(rig);
        await _type(rig, 'graça');
        expect(mapNode('3.2.0'), findsOneWidget);
        await rig.fireDebounce();
        await rig.tapKey('mind-map-find-close');
        await rig.fireDebounce();

        expect(rig.patches(), isEmpty);
        expect(rig.editorState.mindMap, equals(mindMap));
        expect(rig.ms().canUndo, canUndo);
        expect(rig.ms().viewState.collapsed, [
          ['See', 'Miradouros'],
        ]);
      },
      variant: _ios,
    );
  });

  group('AC9 phone painter inputs', () {
    testWidgets(
      'the phone painter gets the current match and the other matches and none once closed',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('1');
        expect(_decorations(rig).selected, '1');

        await _open(rig);
        await _type(rig, 'belém');
        var d = _decorations(rig);
        expect(d.currentMatch, '2.0.1');
        expect(d.findMatches, {'3.1'});
        expect(d.selected, '1');

        await _return(rig);
        d = _decorations(rig);
        expect(d.currentMatch, '3.1');
        expect(d.findMatches, {'2.0.1'});

        await rig.tapKey('mind-map-find-close');
        d = _decorations(rig);
        expect(d.currentMatch, isNull);
        expect(d.findMatches, isEmpty);
        expect(d.selected, '1');
        expect(rig.ms().selection, [1]);
      },
      variant: _ios,
    );
  });

  group('AC15 iPad hardware keyboard', () {
    testWidgets(
      'on an iPad Cmd F opens the bar Cmd G and shift Cmd G step and Esc closes',
      (tester) async {
        final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
        expect(rig.view, findsOneWidget);
        expect(_bar, findsNothing);

        await _cmd(rig, LogicalKeyboardKey.keyF);
        expect(_bar, findsOneWidget);
        expect(_fieldFocused(tester), isTrue);
        await _type(rig, 'belém');
        expect(_counter(), '1 of 2');

        await _cmd(rig, LogicalKeyboardKey.keyG);
        expect(_counter(), '2 of 2');
        await _cmd(rig, LogicalKeyboardKey.keyG);
        expect(_counter(), '1 of 2', reason: 'Cmd G wraps');
        await _cmd(rig, LogicalKeyboardKey.keyG, shift: true);
        expect(_counter(), '2 of 2', reason: 'shift Cmd G wraps back');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rig.settle();
        expect(_bar, findsNothing);

        // With the bar closed, Cmd F opens it again on the last query.
        await _cmd(rig, LogicalKeyboardKey.keyF);
        expect(_bar, findsOneWidget);
        expect(_fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets('on an iPad a held Cmd G repeat does not step again', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
      await _cmd(rig, LogicalKeyboardKey.keyF);
      await _type(rig, 'belém');
      expect(_counter(), '1 of 2');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyG);
      await rig.settle();
      expect(_counter(), '2 of 2');
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyG);
      await rig.settle();
      expect(_counter(), '2 of 2', reason: 'one step per key down');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await rig.settle();
      expect(_counter(), '2 of 2');
    }, variant: _ios);

    testWidgets('on an iPad a held Cmd F repeat does not open the bar again', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await rig.settle();
      expect(_bar, findsOneWidget, reason: 'the key down opens it');

      // Closed while ⌘F is still held: its repeats must not reopen it.
      await tester.tap(_key('mind-map-find-close'));
      await rig.settle();
      expect(_bar, findsNothing);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyF);
      await rig.settle();
      expect(_bar, findsNothing, reason: 'a repeat is not a key down');

      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await rig.settle();
      expect(_bar, findsNothing);
    }, variant: _ios);
  });

  group('AC16 phone button semantics', () {
    testWidgets(
      'on the phone the previous next and close buttons are each one leaf button with its label',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        await _type(rig, 'belém');

        for (final label in ['Previous match', 'Next match', 'Close find']) {
          final nodes = find.semantics.byLabel(label).evaluate().toList();
          expect(nodes, hasLength(1), reason: '$label is one node');
          expect(nodes.single, isSemantics(isButton: true), reason: label);
          expect(nodes.single.childrenCount, 0, reason: '$label is a leaf');
        }
        handle.dispose();
      },
      variant: _ios,
    );
  });
}
