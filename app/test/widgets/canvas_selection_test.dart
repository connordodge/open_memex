// WI #369 (B7, Spec #349 R82; design pack packs/369.md, board X1 cells 01
// and 02): selecting cards on a desktop canvas.
// - A click selects one card alone on the press (no double-tap wait): the
//   card reports Semantics(selected: true) and draws the accent ring (shadow
//   `0 0 0 2 accent`), the glow (`0 0 0 6 accentGlow`) and the drop shadow
//   (`0 8 18 #00000099`), 2 px higher with no relayout. It clears an edge
//   selection.
// - Shift-click adds a card, or drops it when selected. A click on empty
//   canvas space clears the selection. A double click still zooms.
// - Two or more selected show `canvas-selection-chip` 16 px from the right
//   and 12 px above the bottom of the canvas pane, 28 px high:
//   `2 selected · ⌫ removes both`, `<n> selected · ⌫ removes all`.
// Every test runs on macOS (desktop only).
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../support/canvas_wi369.dart';
import '../support/mac_editing.dart';

/// The accent ring: `0 0 0 2 accent`.
bool _wi369Ring(List<BoxShadow> shadows) => shadows.any(
  (s) =>
      s.color == OmColors.accent &&
      s.spreadRadius == 2 &&
      s.blurRadius == 0 &&
      s.offset == Offset.zero,
);

/// The glow: `0 0 0 6 accentGlow`.
bool _wi369Glow(List<BoxShadow> shadows) => shadows.any(
  (s) =>
      s.color == OmColors.accentGlow &&
      s.spreadRadius == 6 &&
      s.blurRadius == 0 &&
      s.offset == Offset.zero,
);

/// The drop shadow: `0 8 18 #00000099`.
bool _wi369Drop(List<BoxShadow> shadows) => shadows.any(
  (s) =>
      s.color == OmColors.dialogShadow &&
      s.offset == const Offset(0, 8) &&
      s.blurRadius == 18 &&
      s.spreadRadius == 0,
);

const _wi369All = [W369.weekly, W369.inbox, W369.reading, W369.q1];

/// Asserts exactly [selected] report the selected semantics and draw the
/// ring, and every other card on the board does neither.
void _wi369ExpectSelected(Wi369Rig r, Set<String> selected) {
  expect(r.selectedIds(), selected);
  for (final id in _wi369All) {
    final on = selected.contains(id);
    expect(
      r.semanticsSelected(id),
      on,
      reason: '$id ${on ? 'is' : 'is not'} selected in semantics',
    );
    expect(
      _wi369Ring(r.shadowsOf(id)),
      on,
      reason: '$id ${on ? 'draws' : 'draws no'} accent ring',
    );
  }
}

void main() {
  group('click', () {
    testWidgets(
      'clicking a card selects it alone with the selected semantics and the ring and clears an edge selection',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final r = await pumpWi369(tester);
        _wi369ExpectSelected(r, const {});

        await r.robot().selectEdge(r.container, W369.linkReading);
        expect(r.inspector, findsOneWidget);

        await r.click(W369.reading);
        _wi369ExpectSelected(r, const {W369.reading});
        expect(r.selection().selectedEdgeId, isNull);
        expect(r.inspector, findsNothing);

        await r.pause();
        await r.click(W369.inbox);
        _wi369ExpectSelected(r, const {W369.inbox});
        semantics.dispose();
      },
      variant: macOnly,
    );

    testWidgets(
      'a selected card draws the accent ring the glow and the drop shadow and lifts 2 px without moving its layout',
      (tester) async {
        final r = await pumpWi369(tester);
        final before = tester.getRect(r.cardBox(W369.reading));
        expect(r.layoutAt(W369.reading), W369.readingAt);
        expect(_wi369Ring(r.shadowsOf(W369.reading)), isFalse);
        expect(_wi369Glow(r.shadowsOf(W369.reading)), isFalse);
        expect(_wi369Drop(r.shadowsOf(W369.reading)), isFalse);

        await r.click(W369.reading);

        final shadows = r.shadowsOf(W369.reading);
        expect(_wi369Ring(shadows), isTrue, reason: 'accent ring');
        expect(_wi369Glow(shadows), isTrue, reason: 'accentGlow glow');
        expect(_wi369Drop(shadows), isTrue, reason: 'drop shadow');
        final after = tester.getRect(r.cardBox(W369.reading));
        expect(after.top, closeTo(before.top - 2, 0.01), reason: 'lifted');
        expect(after.left, closeTo(before.left, 0.01));
        expect(after.size, before.size);
        expect(r.layoutAt(W369.reading), W369.readingAt, reason: 'no relayout');

        // The border stays 1 px line2.
        final card = tester.widget<DecoratedBox>(r.cardBox(W369.reading));
        final border = (card.decoration as BoxDecoration).border! as Border;
        expect(border.top.color, OmColors.line2);
        expect(border.top.width, 1);

        // Unselected cards keep their place and draw none of the three.
        for (final id in [W369.weekly, W369.inbox, W369.q1]) {
          final s = r.shadowsOf(id);
          expect(_wi369Ring(s) || _wi369Glow(s) || _wi369Drop(s), isFalse);
        }
      },
      variant: macOnly,
    );

    testWidgets(
      'a click selects the card in the same frame and a double click still navigates to the zoomed canvas tab',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final r = await pumpWi369(tester);

        await tester.tapAt(
          tester.getCenter(r.node(W369.reading)),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(r.selectedIds(), {W369.reading}, reason: 'no double-tap wait');
        expect(r.semanticsSelected(W369.reading), isTrue);

        await r.pause();
        await r.doubleClick(W369.inbox);
        expect(r.tabs.navigated, [
          const CanvasTab(W369.board, zoomedNoteId: W369.inbox),
        ]);
        semantics.dispose();
      },
      variant: macOnly,
    );
  });

  group('Shift-click and empty space', () {
    testWidgets(
      'Shift clicking a second card adds it and Shift clicking a selected card drops it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final r = await pumpWi369(tester);

        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);
        _wi369ExpectSelected(r, const {W369.reading, W369.inbox});

        await r.pause();
        await r.shiftClick(W369.reading);
        _wi369ExpectSelected(r, const {W369.inbox});

        // A plain click after a Shift-click selects one card alone again.
        await r.pause();
        await r.click(W369.q1);
        _wi369ExpectSelected(r, const {W369.q1});
        semantics.dispose();
      },
      variant: macOnly,
    );

    testWidgets('Shift clicking with nothing selected selects that card', (
      tester,
    ) async {
      final r = await pumpWi369(tester);

      await r.shiftClick(W369.weekly);
      expect(r.selectedIds(), {W369.weekly});
    }, variant: macOnly);

    testWidgets('clicking empty canvas space clears the node selection', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await pumpWi369(tester);
      await r.click(W369.reading);
      await r.pause();
      await r.shiftClick(W369.inbox);
      _wi369ExpectSelected(r, const {W369.reading, W369.inbox});

      await r.pause();
      await r.clickEmpty();
      _wi369ExpectSelected(r, const {});
      expect(r.selection().selectedEdgeId, isNull);
      expect(r.chip, findsNothing);
      semantics.dispose();
    }, variant: macOnly);
  });

  group('selection chip', () {
    testWidgets(
      'the selection chip reads 2 selected removes both for two cards and the removes all wording for three and is absent for zero or one',
      (tester) async {
        final r = await pumpWi369(tester);
        expect(r.chip, findsNothing, reason: 'nothing selected');

        await r.click(W369.reading);
        expect(r.chip, findsNothing, reason: 'one selected');

        await r.pause();
        await r.shiftClick(W369.inbox);
        expect(r.chip, findsOneWidget);
        expect(r.textIn(r.chip), '2 selected · ⌫ removes both');

        await r.pause();
        await r.shiftClick(W369.q1);
        expect(r.textIn(r.chip), '3 selected · ⌫ removes all');

        await r.pause();
        await r.shiftClick(W369.weekly);
        expect(r.textIn(r.chip), '4 selected · ⌫ removes all');

        await r.pause();
        await r.shiftClick(W369.weekly);
        await r.pause();
        await r.shiftClick(W369.q1);
        expect(r.textIn(r.chip), '2 selected · ⌫ removes both');

        await r.pause();
        await r.shiftClick(W369.inbox);
        expect(r.selectedIds(), {W369.reading});
        expect(r.chip, findsNothing, reason: 'back to one selected');

        await r.pause();
        await r.clickEmpty();
        expect(r.chip, findsNothing, reason: 'nothing selected');
      },
      variant: macOnly,
    );

    testWidgets(
      'the selection chip sits 16 px from the right and 12 px above the bottom of the canvas pane and is 28 px high',
      (tester) async {
        final r = await pumpWi369(tester);
        await r.click(W369.reading);
        await r.pause();
        await r.shiftClick(W369.inbox);

        final pane = tester.getRect(r.view());
        final chip = tester.getRect(r.chip);
        expect(chip.right, closeTo(pane.right - 16, 0.5));
        expect(chip.bottom, closeTo(pane.bottom - 12, 0.5));
        expect(chip.height, closeTo(28, 0.5));
      },
      variant: macOnly,
    );
  });
}
