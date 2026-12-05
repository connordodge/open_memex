// WI #333 (Spec #327 R21 outside a table, R22, R23, R26, TD6; pack 333 M1,
// M9): the accessory bar's ninth button, Table, and the keyboard row's
// scroll affordances. While the nine buttons overflow beside "Done" (a 390
// phone, a narrow Split View, text scale above 1) the row scrolls under the
// pinned Done with a 1x28 `line3` hairline and a 10 wide shadow on Done's
// left edge and a 2 px `line3` thumb along its bottom; the first
// overflowing bar after install nudges the row left and back once and sets
// a per-install flag in SettingsController; Reduce Motion plays no nudge
// and leaves the flag unset. When the buttons fit (iPad, M9) there is no
// affordance and no nudge.
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/insert_table_dialog.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart'
    show mobileDeletedNotesProvider;
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/token_store_fakes.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The keyboard row's Done (inside the editor).
Finder _done() => find
    .descendant(
      of: find.byType(MobileEditor),
      matching: find.byKey(mobileEditorDoneKey),
    )
    .last;

Finder _thumb() => find.byKey(mobileAccessoryThumbKey);
Finder _edge() => find.byKey(mobileAccessoryEdgeKey);
Finder _shadow() => find.byKey(mobileAccessoryEdgeShadowKey);

/// The settings the running app holds.
AppSettings _settings(EditorRig rig) => rig.read(settingsProvider);

/// Expects the scroll thumb drawn for the bar's current scroll position:
/// track = the viewport, full thumb = viewport^2 / contents, drawn 8
/// shorter, left = 4 + (viewport - full) x progress, 2 high, 1 above the
/// row's bottom.
void _expectThumb(WidgetTester tester, String state) {
  final position = wi333BarScroll(tester);
  final viewport = position.viewportDimension;
  final contents = viewport + position.maxScrollExtent;
  final progress = position.pixels / position.maxScrollExtent;
  final full = viewport * viewport / contents;
  final track = tester.getRect(wi333BarScrollable());
  final done = tester.getRect(_done());
  expect(_thumb(), findsOneWidget, reason: '$state: thumb');
  final thumb = tester.getRect(_thumb());
  expect(thumb.width, closeTo(full - 8, 0.5), reason: '$state: width');
  expect(
    thumb.left,
    closeTo(track.left + 4 + (viewport - full) * progress, 0.5),
    reason: '$state: left',
  );
  expect(thumb.height, closeTo(2, 0.1), reason: '$state: 2 high');
  expect(thumb.bottom, closeTo(done.bottom - 1, 0.5), reason: '$state: 1 up');
}

void main() {
  holdFontFetches();
  // The nine 39-wide buttons and "Done" at their shipped widths (2 + 9 x 39
  // + 2 = 355 beside a 68.5 wide Done: 33.5 overflow on a 390 phone).
  wi298UseShippedFonts();

  group('AC1 the Table button', () {
    testWidgets(
      'the bar shows nine buttons with Table ninth after Add photo each 39 by 44 points',
      (tester) async {
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        expect(wi333Buttons, hasLength(9));
        Rect? previous;
        for (final (key, label) in wi333Buttons) {
          expect(find.byKey(key), findsOneWidget, reason: label);
          final box = tester.getRect(find.byKey(key));
          expect(box.width, closeTo(39, 0.5), reason: label);
          expect(box.height, closeTo(44, 0.5), reason: label);
          if (previous == null) {
            expect(box.left, closeTo(2, 0.5), reason: 'pad h2: $label');
          } else {
            expect(box.left, closeTo(previous.right, 0.5), reason: label);
            expect(box.top, closeTo(previous.top, 0.5), reason: label);
          }
          previous = box;
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the Table button is one VoiceOver button leaf labelled Insert table',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        expect(find.byKey(wi333TableKey), findsOneWidget);
        final node = tester.getSemantics(find.byKey(wi333TableKey));
        expect(
          node,
          isSemantics(
            label: 'Insert table',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.childrenCount, 0, reason: 'a leaf');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Table button draws the Lucide table2 icon at 22 in fg0', (
      tester,
    ) async {
      await pumpAccessoryEditor(tester);
      final drawn = find.descendant(
        of: find.byKey(wi333TableKey),
        matching: find.byType(Icon),
      );
      expect(drawn, findsOneWidget);
      expect(tester.widget<Icon>(drawn).icon, LucideIcons.table2);
      final glyph = tester
          .widget<RichText>(
            find.descendant(of: drawn, matching: find.byType(RichText)),
          )
          .text
          .style!;
      expect(glyph.fontSize, 22);
      expect(glyph.color, OmColors.fg0);
    }, variant: _ios);

    testWidgets(
      'outside a table a tap on the Table button opens the Insert table dialog',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Buy flour|\n');

        await wi333TapTable(tester);

        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(mobileInsertTableDialogKey),
            matching: find.text('Insert table'),
          ),
          findsOneWidget,
          reason: 'the dialog title',
        );
        expect(wi262Controller(tester).text, 'Buy flour\n', reason: 'as is');
      },
      variant: _ios,
    );

    testWidgets('the VoiceOver tap on the Table button opens the dialog', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour|\n');
      await wi333SettleNudge(tester);
      expect(find.byKey(wi333TableKey), findsOneWidget);
      final node = tester.getSemantics(find.byKey(wi333TableKey));

      node.owner!.performAction(node.id, SemanticsAction.tap);
      await settleMobile(tester);

      expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'two taps on the Table button in the same frame open one dialog',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Buy flour|\n');
        await wi333SettleNudge(tester);
        expect(find.byKey(wi333TableKey), findsOneWidget);
        await tester.ensureVisible(find.byKey(wi333TableKey));
        await tester.pump();
        final at = tester.getCenter(find.byKey(wi333TableKey));

        await tester.tapAt(at);
        await tester.tapAt(at);
        await settleMobile(tester);

        expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
        await tester.tap(find.byKey(mobileInsertTableCancelKey));
        await settleMobile(tester);
        expect(
          find.byKey(mobileInsertTableDialogKey),
          findsNothing,
          reason: 'one Cancel closes every dialog the taps opened',
        );
        expect(
          find.byKey(mobileEditorFieldKey),
          findsOneWidget,
          reason: 'the editor is still open',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'two VoiceOver taps on the Table button in one frame open one dialog',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Buy flour|\n');
        await wi333SettleNudge(tester);
        expect(find.byKey(wi333TableKey), findsOneWidget);
        final node = tester.getSemantics(find.byKey(wi333TableKey));

        // Both actions land before a frame: the second finds the first
        // dialog still opening, with nothing yet on screen to stop it.
        node.owner!.performAction(node.id, SemanticsAction.tap);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);

        expect(
          find.byKey(mobileInsertTableDialogKey),
          findsOneWidget,
          reason: 'one dialog, not one on top of the other',
        );
        await tester.tap(find.byKey(mobileInsertTableCancelKey));
        await settleMobile(tester);
        expect(
          find.byKey(mobileInsertTableDialogKey),
          findsNothing,
          reason: 'one Cancel closes the only dialog',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Table button opens the dialog again after it closed', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour|\n');
      await wi333TapTable(tester);
      expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
      await tester.tap(find.byKey(mobileInsertTableCancelKey));
      await settleMobile(tester);
      expect(find.byKey(mobileInsertTableDialogKey), findsNothing);

      await wi333TapTable(tester);

      expect(find.byKey(mobileInsertTableDialogKey), findsOneWidget);
    }, variant: _ios);
  });

  group('AC11 a read only note', () {
    testWidgets(
      'on a read only note the Table button opens no dialog and changes nothing',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Buy flour|\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);

        await wi333TapTable(tester);

        expect(find.byKey(mobileInsertTableDialogKey), findsNothing);
        expect(wi262Controller(tester).text, 'Buy flour\n');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );
  });

  group('AC2 the scrolling bar on a 390 phone', () {
    testWidgets(
      'on a 390 phone the button row scrolls under a pinned Done to the Table button',
      (tester) async {
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        final done = tester.getRect(_done());
        expect(done.right, closeTo(390, 0.5), reason: 'Done at the end');
        final position = wi333BarScroll(tester);
        expect(position.pixels, closeTo(0, 0.5), reason: 'at rest');
        expect(find.byKey(wi333TableKey), findsOneWidget);
        expect(
          tester.getRect(find.byKey(wi333TableKey)).right,
          greaterThan(done.left),
          reason: 'at rest the Table button runs under Done',
        );

        position.jumpTo(position.maxScrollExtent);
        await tester.pump();

        expect(tester.getRect(_done()), done, reason: 'Done stays pinned');
        expect(
          tester.getRect(find.byKey(wi333TableKey)).right,
          lessThanOrEqualTo(done.left + 0.5),
          reason: 'scrolled to the end the Table button shows whole',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'an overflowing bar draws the 1 by 28 line3 hairline on the left edge of Done',
      (tester) async {
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        final done = tester.getRect(_done());
        expect(_edge(), findsOneWidget);
        final edge = tester.getRect(_edge());
        expect(edge.width, closeTo(1, 0.1));
        expect(edge.height, closeTo(28, 0.5));
        expect(edge.right, closeTo(done.left, 0.5), reason: 'on Done edge');
        expect(edge.top, closeTo(done.top + 8, 0.5), reason: '8 from top');
        expect(wi333Decoration(tester, _edge())?.color, OmColors.line3);

        final position = wi333BarScroll(tester);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(tester.getRect(_edge()), edge, reason: 'pinned with Done');
      },
      variant: _ios,
    );

    testWidgets(
      'an overflowing bar draws a 10 wide shadow fading to black at 45 percent left of the hairline',
      (tester) async {
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        final done = tester.getRect(_done());
        expect(_shadow(), findsOneWidget);
        expect(_edge(), findsOneWidget);
        final shadow = tester.getRect(_shadow());
        expect(shadow.width, closeTo(10, 0.1));
        expect(shadow.right, closeTo(tester.getRect(_edge()).left, 0.5));
        expect(shadow.top, closeTo(done.top, 0.5));
        expect(shadow.height, closeTo(done.height, 0.5), reason: 'row high');
        final gradient = wi333Decoration(tester, _shadow())?.gradient;
        expect(gradient, isA<LinearGradient>());
        final linear = gradient! as LinearGradient;
        final begin = linear.begin.resolve(TextDirection.ltr);
        final end = linear.end.resolve(TextDirection.ltr);
        expect(begin.x, lessThan(end.x), reason: 'left to right');
        expect(begin.y, closeTo(end.y, 0.01), reason: 'horizontal');
        expect(linear.colors.first.a, closeTo(0, 0.01), reason: 'clear left');
        final dark = linear.colors.last;
        expect(dark.r, closeTo(0, 0.01));
        expect(dark.g, closeTo(0, 0.01));
        expect(dark.b, closeTo(0, 0.01));
        expect(dark.a, closeTo(0.45, 0.01), reason: 'black at 45 percent');
      },
      variant: _ios,
    );

    testWidgets(
      'the 2 point line3 scroll thumb tracks the scroll position along the bottom of the bar',
      (tester) async {
        await pumpAccessoryEditor(tester);
        await wi333SettleNudge(tester);
        final position = wi333BarScroll(tester);
        expect(position.maxScrollExtent, greaterThan(30), reason: 'overflow');
        _expectThumb(tester, 'at rest');
        final decoration = wi333Decoration(tester, _thumb());
        expect(decoration?.color, OmColors.line3);
        expect(decoration?.borderRadius, BorderRadius.circular(1));

        position.jumpTo(position.maxScrollExtent / 2);
        await tester.pump();
        _expectThumb(tester, 'half way');

        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        _expectThumb(tester, 'at the end');
        final atEnd = tester.getRect(_thumb());
        final track = tester.getRect(wi333BarScrollable());
        expect(
          atEnd.right,
          closeTo(track.right - 4, 0.5),
          reason: 'the thumb ends 4 before the track end',
        );
      },
      variant: _ios,
    );
  });

  group('AC3 the fit rule', () {
    testWidgets(
      'at iPad width all nine buttons fit with no thumb no shadow and no nudge',
      (tester) async {
        final rig = await wi333PumpBarless(tester, size: MobileSize.iPad);

        final xs = await wi333BarUp(tester);

        expect(find.byKey(wi333TableKey), findsOneWidget, reason: 'nine');
        final done = tester.getRect(_done());
        expect(
          tester.getRect(find.byKey(wi333TableKey)).right,
          lessThanOrEqualTo(done.left + 0.5),
          reason: 'the Table button fits beside Done',
        );
        expect(wi333BarScroll(tester).maxScrollExtent, closeTo(0, 0.5));
        expect(_thumb(), findsNothing, reason: 'no thumb');
        expect(_edge(), findsNothing, reason: 'no hairline');
        expect(_shadow(), findsNothing, reason: 'no shadow');
        expect(xs, isNotEmpty);
        expect(wi333Departures(xs), 0, reason: 'no nudge');
        expect(
          _settings(rig).tableBarNudgeShown,
          isFalse,
          reason: 'a bar that fits leaves the nudge for an overflowing one',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'an iPad narrowed to a 375 wide Split View gets the scrolling affordances',
      (tester) async {
        await pumpAccessoryEditor(tester, size: MobileSize.iPad);
        await wi333SettleNudge(tester);
        expect(find.byKey(wi333TableKey), findsOneWidget, reason: 'nine');
        expect(_thumb(), findsNothing, reason: 'fits at full width');

        tester.view.physicalSize = const Size(375, 820);
        await settleMobile(tester);
        await wi333SettleNudge(tester);

        expect(wi333BarScroll(tester).maxScrollExtent, greaterThan(0));
        expect(_edge(), findsOneWidget, reason: 'hairline');
        expect(_shadow(), findsOneWidget, reason: 'shadow');
        _expectThumb(tester, 'Split View');
      },
      variant: _ios,
    );

    testWidgets(
      'above text scale 1 the buttons are 44 wide and the scrolling affordances apply',
      (tester) async {
        await pumpAccessoryEditor(tester, textScale: 1.3);
        await wi333SettleNudge(tester);
        for (final (key, label) in wi333Buttons) {
          expect(find.byKey(key), findsOneWidget, reason: label);
          final box = tester.getRect(find.byKey(key));
          expect(box.width, closeTo(44, 0.5), reason: label);
          expect(box.height, closeTo(44, 0.5), reason: label);
        }
        expect(_edge(), findsOneWidget, reason: 'hairline');
        expect(_shadow(), findsOneWidget, reason: 'shadow');
        _expectThumb(tester, 'text scale 1.3');
      },
      variant: _ios,
    );

    for (final (name, scale) in [
      (
        'an iPad at text scale 1.3 fits with no affordances until Split View makes it overflow',
        1.3,
      ),
      (
        'an iPad at text scale 2 fits with no affordances until Split View makes it overflow',
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpAccessoryEditor(
          tester,
          size: MobileSize.iPad,
          textScale: scale,
        );
        await wi333SettleNudge(tester);
        for (final (key, label) in wi333Buttons) {
          expect(
            tester.getSize(find.byKey(key)).width,
            closeTo(44, 0.5),
            reason: '$label at $scale',
          );
        }
        // 9 x 44 + 4 = 400 still sits beside Done on a full width iPad:
        // the fit rule (Spec R22: "whenever the 9 buttons don't fit")
        // shows no affordance there.
        expect(
          wi333BarScroll(tester).maxScrollExtent,
          0,
          reason: 'fits at $scale',
        );
        expect(_edge(), findsNothing, reason: 'hairline at $scale');
        expect(_shadow(), findsNothing, reason: 'shadow at $scale');
        expect(_thumb(), findsNothing, reason: 'thumb at $scale');

        tester.view.physicalSize = const Size(375, 820);
        await settleMobile(tester);
        await wi333SettleNudge(tester);
        expect(
          wi333BarScroll(tester).maxScrollExtent,
          greaterThan(0),
          reason: 'Split View at $scale',
        );
        expect(_edge(), findsOneWidget, reason: 'hairline, Split View');
        expect(_shadow(), findsOneWidget, reason: 'shadow, Split View');
        _expectThumb(tester, 'Split View at $scale');
      }, variant: _ios);
    }
  });

  group('AC4 the one time nudge', () {
    testWidgets(
      'the first overflowing bar nudges the row 35 points left and back once and sets the flag',
      (tester) async {
        final rig = await wi333PumpBarless(tester);
        expect(_settings(rig).tableBarNudgeShown, isFalse, reason: 'fresh');

        final xs = await wi333BarUp(tester);

        expect(xs, isNotEmpty, reason: 'the Table button is built');
        final rest = xs.last;
        expect(rest, closeTo(2 + 8 * 39, 0.5), reason: 'back at rest');
        final reach = rest - xs.reduce(math.min);
        final overflow = wi333BarScroll(tester).maxScrollExtent;
        expect(overflow, greaterThan(30), reason: 'the bar overflows');
        expect(
          reach,
          inInclusiveRange(overflow - 0.5, 35.5),
          reason: 'slides left by the overflow (35 on the board)',
        );
        expect(
          xs.every((x) => x <= rest + 0.5),
          isTrue,
          reason: 'only leftwards',
        );
        expect(wi333Departures(xs), 1, reason: 'once');
        expect(_settings(rig).tableBarNudgeShown, isTrue, reason: 'flag set');
      },
      variant: _ios,
    );

    testWidgets('after the first nudge later bars do not nudge', (
      tester,
    ) async {
      final rig = await wi333PumpBarless(tester);
      expect(wi333Departures(await wi333BarUp(tester)), 1, reason: 'first');

      for (var i = 0; i < 2; i++) {
        await wi333BarDown(tester, rig);
        final xs = await wi333BarUp(tester);
        expect(xs, isNotEmpty);
        expect(wi333Departures(xs), 0, reason: 'bar ${i + 2}');
      }
      expect(_settings(rig).tableBarNudgeShown, isTrue);
    }, variant: _ios);

    testWidgets(
      'with the flag set from an earlier launch the first bar does not nudge',
      (tester) async {
        final rig = await wi333PumpBarless(tester);
        await rig.read(settingsProvider.notifier).setTableBarNudgeShown(true);
        await tester.pump();
        expect(_settings(rig).tableBarNudgeShown, isTrue);

        final xs = await wi333BarUp(tester);

        expect(xs, isNotEmpty);
        expect(wi333Departures(xs), 0, reason: 'no nudge');
      },
      variant: _ios,
    );

    // iOS reports Reduce Motion as `reduceMotion` only; Android's Remove
    // animations is `disableAnimations`. Either one stops the nudge.
    for (final (name, features) in [
      (
        'with Reduce Motion the bar does not nudge and the flag stays unset',
        const FakeAccessibilityFeatures(reduceMotion: true),
      ),
      (
        'with Remove animations the bar does not nudge and the flag stays unset',
        const FakeAccessibilityFeatures(disableAnimations: true),
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await wi333PumpBarless(tester);
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pump();

        final still = await wi333BarUp(tester);

        expect(still, isNotEmpty);
        expect(wi333Departures(still), 0, reason: 'no nudge');
        expect(_settings(rig).tableBarNudgeShown, isFalse, reason: 'unset');

        // Reduce Motion off: the next overflowing bar is the first nudge.
        await wi333BarDown(tester, rig);
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
        await tester.pump();
        final moved = await wi333BarUp(tester);
        expect(wi333Departures(moved), 1, reason: 'the nudge plays now');
        expect(_settings(rig).tableBarNudgeShown, isTrue);
      }, variant: _ios);
    }

    testWidgets(
      'above text scale 1 the nudge slides the row 35 points and no further and animates',
      (tester) async {
        final gate = ValueNotifier(false);
        addTearDown(gate.dispose);
        final rig = await pumpAccessoryEditor(
          tester,
          textScale: 1.3,
          overrides: [wi333GatedBar(gate)],
        );
        await rig.keyboardDown(tester);
        gate.value = true;
        await tester.pump();

        final xs = await wi333BarUp(tester);

        final overflow = wi333BarScroll(tester).maxScrollExtent;
        expect(overflow, greaterThan(40), reason: 'more overhangs than 35');
        final rest = xs.last;
        expect(rest - xs.reduce(math.min), closeTo(35, 0.5), reason: 'capped');
        expect(wi333Departures(xs), 1, reason: 'once');
        final between = xs.where((x) => x < rest - 2 && x > rest - 33);
        expect(
          between.length,
          greaterThanOrEqualTo(4),
          reason: 'the row glides, it does not jump',
        );
        expect(_settings(rig).tableBarNudgeShown, isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'a drag during the nudge keeps the row where the person left it',
      (tester) async {
        final gate = ValueNotifier(false);
        addTearDown(gate.dispose);
        final rig = await pumpAccessoryEditor(
          tester,
          textScale: 1.3,
          overrides: [wi333GatedBar(gate)],
        );
        await rig.keyboardDown(tester);
        gate.value = true;
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(
          bottom: wi261KeyboardHeight,
        );
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final scroll = wi333BarScroll(tester);
        expect(scroll.pixels, inExclusiveRange(1, 35), reason: 'sliding out');

        // The person takes the row over mid-slide (a drag ends the slide
        // animation the same way) and leaves it at 60.
        scroll.jumpTo(60);
        await wi333SettleNudge(tester);

        expect(
          scroll.pixels,
          closeTo(60, 0.5),
          reason: 'the row stays where it was left, not slid back to 0',
        );
      },
      variant: _ios,
    );

    test(
      'the nudge flag starts unset and persists across a relaunch',
      () async {
        SharedPreferences.setMockInitialValues({});
        final settings = await loadSettingsKeepingPickedBinary();
        expect(settings.state.tableBarNudgeShown, isFalse);

        await settings.setTableBarNudgeShown(true);
        expect(settings.state.tableBarNudgeShown, isTrue);

        final reloaded = await relaunchSettings();
        expect(reloaded.state.tableBarNudgeShown, isTrue);
        expect(
          reloaded.state.checkSpelling,
          isTrue,
          reason: 'other settings keep their values',
        );
      },
    );

    test('the nudge flag survives an unrelated settings change', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await loadSettingsKeepingPickedBinary();
      await settings.setTableBarNudgeShown(true);

      await settings.setCheckSpelling(false);

      expect(settings.state.tableBarNudgeShown, isTrue);
      expect(
        settings.state.copyWith(checkGrammar: false).tableBarNudgeShown,
        isTrue,
      );
    });
  });
}
