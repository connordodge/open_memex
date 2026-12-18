// WI #376 (C6, Spec #349 R40-R42; design pack 376 "Phone"): contracts of the
// phone Find bar that mobile_map_find_test.dart's journeys leave open: a tap
// on a card while Find is open only closes it, the buttons' 36x44 hit areas,
// the folded-match hint 8 under the bar, the bar 8 under the conflict
// banner, and an iPad's Cmd G on a closed bar opening it on the last query.
// Invented note text only.
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

Finder _key(String key) => find.byKey(Key(key));

Finder get _bar => _key('mind-map-find-bar');

Finder get _field => find.descendant(
  of: _key('mind-map-find-field'),
  matching: find.byType(EditableText),
  matchRoot: true,
);

String _counter() => [
  for (final e
      in find
          .descendant(
            of: _key('mind-map-find-counter'),
            matching: find.byType(RichText),
            matchRoot: true,
          )
          .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join().trim();

Future<void> _open(MobileMapRig rig) async {
  rig.read(mindMapFindStateProvider(mobileMapId).notifier).open();
  await rig.settle();
  expect(_bar, findsOneWidget, reason: 'the Find bar opened');
}

Future<void> _type(MobileMapRig rig, String text) async {
  await rig.tester.enterText(_field, text);
  await rig.settle();
}

/// The soft keyboard's return key (Next).
Future<void> _return(MobileMapRig rig) async {
  await rig.tester.testTextInput.receiveAction(TextInputAction.next);
  await rig.settle();
}

/// Raises a soft keyboard [height] tall (logical px) over the map.
Future<void> _keyboard(MobileMapRig rig, double height) async {
  final tester = rig.tester;
  tester.view.viewInsets = FakeViewPadding(
    bottom: height * tester.view.devicePixelRatio,
  );
  addTearDown(tester.view.resetViewInsets);
  await rig.settle();
}

/// The part of the map host between the Find bar and the keyboard
/// [keyboard] tall: where Find centres the current match.
Rect _between(MobileMapRig rig, {double keyboard = 0}) {
  final tester = rig.tester;
  final view = rig.viewRect;
  final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  return Rect.fromLTRB(
    view.left,
    tester.getRect(_bar).bottom,
    view.right,
    math.min(view.bottom, screen - keyboard),
  );
}

/// The decorations the phone map hands its painter.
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

void main() {
  holdFontFetches();

  group('AC14 the phone Find bar', () {
    testWidgets(
      'a tap on a card while Find is open closes Find and selects nothing',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        await _type(rig, 'belém');
        expect(rig.ms().selection, isNull);

        await tester.tapAt(rig.rectOf('2.0').center);
        await rig.settle();

        expect(_bar, findsNothing);
        expect(rig.ms().selection, isNull, reason: 'the tap only closed Find');
        expect(rig.sheet, findsNothing);

        // With Find closed the same tap selects as before.
        await tester.tapAt(rig.rectOf('2.0').center);
        await rig.settle();
        expect(rig.ms().selection, [2, 0]);
      },
      variant: _ios,
    );

    testWidgets(
      'the previous next and close buttons have 36 by 44 hit areas around 32 px boxes',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        await _type(rig, 'belém');
        for (final key in [
          'mind-map-find-previous',
          'mind-map-find-next',
          'mind-map-find-close',
        ]) {
          final box = tester.getRect(_key(key));
          expect(box.size, const Size(32, 32), reason: key);
          final hit = tester.getRect(
            find
                .ancestor(of: _key(key), matching: find.byType(GestureDetector))
                .first,
          );
          expect(hit.width, closeTo(36, 0.5), reason: '$key hit width');
          expect(hit.height, closeTo(44, 0.5), reason: '$key hit height');
          expect(hit.center.dx, closeTo(box.center.dx, 0.5), reason: key);
          expect(hit.center.dy, closeTo(box.center.dy, 0.5), reason: key);
        }
        final bar = tester.getRect(_bar);
        expect(
          tester.getRect(_key('mind-map-find-close')).right,
          closeTo(bar.right - 6, 1),
          reason: 'the close box ends 6 in from the bar',
        );
      },
      variant: _ios,
    );

    testWidgets('the folded-match hint sits 8 under the bar', (tester) async {
      final rig = await pumpMobileMap(tester);
      await _open(rig);
      await _type(rig, 'graça');
      final hint = tester.getRect(_key('mind-map-find-hint'));
      final bar = tester.getRect(_bar);
      expect(hint.top - bar.bottom, closeTo(8, 1));
    }, variant: _ios);

    testWidgets('the bar goes 8 under the conflict banner when both show', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      // Taps the task box of Book by Friday (1.1), then another device
      // stores the same line changed: the debounced save conflicts.
      final stored = rig.notes.notes[mobileMapId]!.body;
      await rig.actualSizeOn('1.1');
      final card = rig.rectOf('1.1');
      await rig.tester.tapAt(Offset(card.left + 20.5, card.center.dy));
      await rig.settle();
      rig.notes.foreignWrite(
        mobileMapId,
        body: stored.replaceFirst(
          '  - [ ] Book by Friday\n',
          '  - [ ] Book by Thursday\n',
        ),
        bumpRevision: false,
      );
      await rig.fireDebounce();
      await rig.settle();
      expect(rig.editorState.status, SaveStatus.conflict);
      final banner = _key('mobile-map-conflict');
      expect(banner, findsOneWidget);

      await _open(rig);

      final b = tester.getRect(banner);
      final bar = tester.getRect(_bar);
      expect(bar.top - b.bottom, closeTo(8, 1), reason: 'under the banner');
      expect(bar.left, closeTo(b.left, 0.5));
      expect(bar.right, closeTo(b.right, 0.5));
    }, variant: _ios);
  });

  group('AC15 iPad hardware keyboard', () {
    testWidgets(
      'on an iPad Cmd G on a closed bar opens it on the last query and steps',
      (tester) async {
        final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
        await _open(rig);
        await _type(rig, 'belém');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rig.settle();
        expect(_bar, findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await rig.settle();

        expect(_bar, findsOneWidget);
        expect(_counter(), '2 of 2');
      },
      variant: _ios,
    );
  });
  group('AC6 phone centring motion (D18)', () {
    const motion = MindMapAnimationConfig(
      reflowDuration: Duration(milliseconds: 200),
    );

    double offCentre(MobileMapRig rig, WidgetTester tester) {
      final bar = tester.getRect(_bar).bottom;
      final view = rig.viewRect;
      final visible = Rect.fromLTRB(view.left, bar, view.right, view.bottom);
      return (rig.rectOf('3.1').center - visible.center).distance;
    }

    testWidgets(
      'with Reduce Motion the current match is centred after one frame',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: motion);
        await _open(rig);
        await _type(rig, 'belém');
        await rig.settle();
        expect(
          offCentre(rig, tester),
          greaterThan(20),
          reason: 'Tower is away',
        );

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();

        expect(offCentre(rig, tester), lessThan(2));
      },
      variant: _ios,
    );

    testWidgets('with motion on the centring animates to the centre', (
      tester,
    ) async {
      final rig = await pumpMobileMap(
        tester,
        animation: motion,
        reduceMotion: false,
      );
      await _open(rig);
      await _type(rig, 'belém');
      await tester.pump(const Duration(seconds: 1));
      await rig.settle();
      expect(offCentre(rig, tester), greaterThan(20), reason: 'Tower is away');

      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(
        offCentre(rig, tester),
        greaterThan(2),
        reason: 'one frame in, the viewport is still on its way',
      );
      await tester.pump(const Duration(seconds: 1));
      await rig.settle();
      expect(offCentre(rig, tester), lessThan(2));
    }, variant: _ios);
  });

  group('AC6 phone re-centring while Find is open', () {
    const keyboard = 300.0;

    testWidgets(
      'reopening Find on a kept query centres the match again once the keyboard is up',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        await _type(rig, 'belém');
        await rig.tapKey('mind-map-find-close');
        expect(_bar, findsNothing);

        // Reopened on the kept query: centred before the keyboard is up.
        await _open(rig);
        expect(_counter(), '1 of 2');
        expect(_decorations(rig).currentMatch, '2.0.1', reason: 'the bakery');

        await _keyboard(rig, keyboard);

        final visible = _between(rig, keyboard: keyboard);
        final card = rig.rectOf('2.0.1').center;
        expect(card.dx, closeTo(visible.center.dx, 1));
        expect(card.dy, closeTo(visible.center.dy, 1));
      },
      variant: _ios,
    );

    testWidgets(
      'the keyboard falling centres the match in the room it leaves',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _keyboard(rig, keyboard);
        await _open(rig);
        await _type(rig, 'belém');
        final raised = rig.rectOf('2.0.1').center;

        await _keyboard(rig, 0);

        final visible = _between(rig);
        final card = rig.rectOf('2.0.1').center;
        expect(card.dy, closeTo(visible.center.dy, 1));
        expect(card.dy, isNot(closeTo(raised.dy, 20)), reason: 'it moved');
      },
      variant: _ios,
    );

    testWidgets('a keyboard change after the person panned moves nothing', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await _open(rig);
      await _type(rig, 'belém');

      final before = rig.rectOf('2.0.1');
      final low = Offset(rig.viewRect.center.dx, rig.viewRect.bottom - 40);
      await tester.dragFrom(low, const Offset(0, -30));
      await rig.settle();
      final panned = rig.rectOf('2.0.1');
      expect(_bar, findsOneWidget, reason: 'a drag does not close Find');
      expect(
        panned.center.dy,
        closeTo(before.center.dy - 30, 1),
        reason: 'the person panned',
      );

      await _keyboard(rig, keyboard);

      final after = rig.rectOf('2.0.1');
      expect(after.center.dx, closeTo(panned.center.dx, 0.5));
      expect(after.center.dy, closeTo(panned.center.dy, 0.5));
    }, variant: _ios);

    testWidgets(
      'a field that takes the focus hides the sheet and centres the match in the room it frees',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _open(rig);
        await _type(rig, 'belém');
        await rig.tapKey('mind-map-find-close');
        await rig.selectNode('3.1');
        expect(rig.sheet, findsOneWidget);

        await _open(rig);
        expect(rig.sheet, findsNothing, reason: 'hidden while typing');
        expect(_decorations(rig).currentMatch, '2.0.1');

        // Centred in the room the sheet leaves: under the bar and down to
        // the screen's bottom (the tab bar C2 brings back after the sheet
        // goes narrows the host by up to its own 49 px), never in the part
        // above the sheet.
        final screen =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        final freed = (tester.getRect(_bar).bottom + screen) / 2;
        final card = rig.rectOf('2.0.1').center;
        expect(card.dx, closeTo(rig.viewRect.center.dx, 1));
        expect(card.dy, closeTo(freed, 30));
        expect(card.dy, greaterThan(freed - 30));
      },
      variant: _ios,
    );
  });

  group('AC4 the phone counter shows the whole count', () {
    final body = [for (var i = 1; i <= 12; i++) '- Tram $i\n'].join();

    for (final (scale, name) in [
      (1.0, 'at text scale 1 12 of 12 stays whole inside the bar'),
      (1.5, 'at text scale 1.5 12 of 12 stays whole inside the bar'),
    ]) {
      testWidgets(name, (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = await pumpMobileMap(tester, title: 'Plan', body: body);
        await _open(rig);
        await _type(rig, 'tram');
        expect(_counter(), '1 of 12');
        await rig.tapKey('mind-map-find-previous');
        expect(_counter(), '12 of 12');

        final box = tester.getRect(_key('mind-map-find-counter'));
        final text = tester.getRect(
          find.descendant(
            of: _key('mind-map-find-counter'),
            matching: find.byType(Text),
          ),
        );
        final bar = tester.getRect(_bar);
        // A paragraph in a box narrower than its text reports the box's width
        // and clips the glyphs, so the rects cannot tell: the paragraph must
        // be laid out at its own intrinsic width (a clipped count fails).
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: _key('mind-map-find-counter'),
            matching: find.byType(RichText),
          ),
        );
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
          reason: 'the count is laid out whole, not clipped by its box',
        );
        expect(text.left, greaterThanOrEqualTo(box.left - 0.5));
        expect(text.right, lessThanOrEqualTo(box.right + 0.5), reason: 'whole');
        expect(box.right, lessThanOrEqualTo(bar.right));
        expect(box.width, lessThanOrEqualTo(96.5), reason: 'the phone cap');
        expect(box.width, greaterThanOrEqualTo(43.5), reason: 'the pack 44');
        expect(bar.size, const Size(366, 44), reason: 'the bar keeps its size');
        expect(
          tester.getSize(_key('mind-map-find-field')).width,
          greaterThan(40),
        );
        expect(
          tester.getRect(_key('mind-map-find-field')).right,
          lessThanOrEqualTo(box.left),
        );
      }, variant: _ios);
    }
  });

  group('AC11 phone Find keeps its outlines while a live change glows', () {
    testWidgets(
      'the current match outline stays at full strength while a glow fades',
      (tester) async {
        final rig = await pumpMobileMap(tester, reduceMotion: false);
        // At 100% the outline is 2 px thick.
        await rig.actualSizeOn('2.0.1');
        await _open(rig);
        await _type(rig, 'belém');
        expect(_decorations(rig).currentMatch, '2.0.1');
        Future<int> level() async {
          // Find's outline sits 4 map px outside the card, 2 map px thick.
          final card = rig.rectOf('2.0.1');
          final zoom = rig.viewport()!.zoom;
          final px = await rig.pixels(
            Rect.fromLTWH(
              card.center.dx.floorToDouble(),
              (card.top - 5 * zoom).floorToDouble(),
              1,
              (2 * zoom).ceilToDouble() + 1,
            ),
          );
          var best = 0;
          for (var i = 0; i + 2 < px.length; i += 4) {
            best = math.max(best, px[i] + px[i + 1] + px[i + 2]);
          }
          return best;
        }

        final steady = await level();
        expect(steady, greaterThan(300), reason: 'the outline is drawn');

        rig.notes.foreignWrite(
          mobileMapId,
          body: rig.notes.notes[mobileMapId]!.body.replaceFirst(
            '    - Belém bakery\n',
            '    - Belém bakery\n    - Belém pier kiosk\n',
          ),
        );
        await rig.poll();
        expect(_decorations(rig).glow, isNotEmpty, reason: 'the node glows');
        expect(_decorations(rig).currentMatch, '2.0.1');

        // Three seconds after the change the glow starts to fade.
        await rig.advance(const Duration(milliseconds: 2999));
        rig.clock.advance(const Duration(milliseconds: 1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(_decorations(rig).glow, isNotEmpty, reason: 'still fading');

        expect(
          await level(),
          steady,
          reason: 'the fading glow takes none of the outline with it',
        );
      },
      variant: _ios,
    );
  });

  group('AC8 phone find step', () {
    testWidgets(
      'stepping over a folded match and on sends no PATCH and keeps the map state',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final mindMap = rig.editorState.mindMap;
        final canUndo = rig.ms().canUndo;

        await _open(rig);
        await _type(rig, 'graça');
        expect(mapNode('3.2.0'), findsOneWidget, reason: 'unfolded for find');
        await _type(rig, 'belém');
        expect(mapNode('3.2.0'), findsNothing, reason: 'folded again');
        await _return(rig);
        await _return(rig);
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
}
