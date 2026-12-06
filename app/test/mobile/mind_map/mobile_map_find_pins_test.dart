// WI #376 (C6, Spec #349 R40-R42; design pack 376 "Phone"): contracts of the
// phone Find bar that mobile_map_find_test.dart's journeys leave open: a tap
// on a card while Find is open only closes it, the buttons' 36x44 hit areas,
// the folded-match hint 8 under the bar, the bar 8 under the conflict
// banner, and an iPad's Cmd G on a closed bar opening it on the last query.
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
}
