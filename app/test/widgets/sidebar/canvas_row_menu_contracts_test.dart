// WI #370 (B8, Spec #349 R84, R86; design pack 370, boards C3, C4, C5): the
// contracts of canvas_row_menu.dart and the rail's right-click that
// canvas_row_menu_test.dart leaves open: the inline error clearing, a rename
// in flight, the numpad Return, the Cancel focus ring, the menu's hover and
// click-outside, and the open row's text colour.
//
// Invented canvas titles only; no real vault.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/canvas_wi370.dart';

/// A [Wi370Canvas] whose rename waits for [gate] before it records anything.
class _Wi370SlowCanvas extends Wi370Canvas {
  final gate = Completer<void>();
  int started = 0;

  @override
  Future<CanvasInfo> renameCanvas({
    required String canvasId,
    required String title,
    required int expectedVersion,
  }) async {
    started++;
    await gate.future;
    return super.renameCanvas(
      canvasId: canvasId,
      title: title,
      expectedVersion: expectedVersion,
    );
  }
}

/// The BoxDecoration of the first Container under [finder].
BoxDecoration _wi370Decoration(WidgetTester tester, Finder finder) {
  final container = tester.widget<Container>(
    find.descendant(of: finder, matching: find.byType(Container)).first,
  );
  return container.decoration! as BoxDecoration;
}

/// The colour of the first Text under [finder] with data [text].
Color? _wi370TextColor(WidgetTester tester, Finder finder, String text) {
  final element = find
      .descendant(of: finder, matching: find.text(text))
      .evaluate()
      .first;
  final widget = element.widget as Text;
  return widget.style?.color ??
      DefaultTextStyle.of(element).style.merge(widget.style).color;
}

bool _wi370Ring(BoxDecoration d) => (d.boxShadow ?? const <BoxShadow>[]).any(
  (s) => s.color == OmColors.accent && s.spreadRadius == 4,
);

Future<TestGesture> _wi370Mouse(WidgetTester tester, Offset at) async {
  // The mouse device may already be added by an earlier click in the test;
  // only a mouse that has never been seen needs its add event.
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.moveTo(at);
  await tester.pump();
  return gesture;
}

void main() {
  group('rename dialog contracts', () {
    testWidgets(
      'the inline rename error clears once the text changes but not when only the selection moves',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'title_conflict',
          'a canvas titled Q1 plans already exists',
        );
        await r.openRename(W370.weekly);
        await r.type('Q1 plans');
        await r.enter();
        expect(r.renameError, findsOneWidget);

        // Same text, caret moved: the error still answers it.
        r.fieldController.selection = const TextSelection.collapsed(offset: 2);
        await tester.pump();
        expect(r.renameError, findsOneWidget, reason: 'selection only');

        // Different text: the error is gone.
        await r.type('Q1 plans 2');
        expect(r.renameError, findsNothing, reason: 'text edited');
        expect(r.renameDialog, findsOneWidget);
      },
    );

    testWidgets(
      'after an inline error the dialog can be submitted again with new text',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'title_conflict',
          'a canvas titled Q1 plans already exists',
        );
        await r.openRename(W370.weekly);
        await r.type('Q1 plans');
        await r.enter();
        expect(r.renameError, findsOneWidget);
        expect(
          _wi370Decoration(tester, r.renameConfirm).color,
          OmColors.accent,
          reason: 'Rename is enabled again after the failure',
        );

        r.canvas.writeError = null;
        await r.type('Q1 plans 2');
        await r.enter();

        expect(r.canvas.renames.map((e) => e.title), [
          'Q1 plans',
          'Q1 plans 2',
        ]);
        expect(r.renameDialog, findsNothing);
      },
    );

    testWidgets(
      'while a rename is in flight Return and the Rename button send nothing more',
      (tester) async {
        final slow = _Wi370SlowCanvas();
        final r = await pumpWi370(tester, canvas: slow);
        await r.openRename(W370.weekly);
        final disabled = OmColors.accent.withAlpha(102);
        await r.type('Weekly review 2');
        expect(
          _wi370Decoration(tester, r.renameConfirm).color,
          OmColors.accent,
          reason: 'enabled once the text changed',
        );

        await r.enter();
        expect(slow.started, 1);
        expect(r.renameDialog, findsOneWidget, reason: 'still waiting');
        expect(
          _wi370Decoration(tester, r.renameConfirm).color,
          disabled,
          reason: 'Rename looks disabled while in flight',
        );

        await r.enter();
        await r.tapKey(r.renameConfirm);
        expect(slow.started, 1, reason: 'no second request');

        slow.gate.complete();
        await r.land();
        expect(slow.renames, hasLength(1));
        expect(r.renameDialog, findsNothing);
      },
    );

    testWidgets('Rename is drawn at accent 40 percent while disabled', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.weekly);

      expect(
        _wi370Decoration(tester, r.renameConfirm).color,
        OmColors.accent.withAlpha(102),
        reason: 'unchanged title',
      );
      await r.type('Weekly review 2');
      expect(_wi370Decoration(tester, r.renameConfirm).color, OmColors.accent);
      await r.type('   ');
      expect(
        _wi370Decoration(tester, r.renameConfirm).color,
        OmColors.accent.withAlpha(102),
        reason: 'blank',
      );
    });

    testWidgets('the numpad Return renames', (tester) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.weekly);
      await r.type('Weekly review 2');

      await r.press(LogicalKeyboardKey.numpadEnter);

      expect(r.canvas.renames, hasLength(1));
      expect(r.renameDialog, findsNothing);
    });
  });

  group('delete confirm contracts', () {
    testWidgets('the numpad Return cancels the delete confirm', (tester) async {
      final r = await pumpWi370(tester);
      await r.openDelete(W370.weekly);

      await r.press(LogicalKeyboardKey.numpadEnter);

      expect(r.deleteDialog, findsNothing);
      expect(r.canvas.deletes, isEmpty);
    });

    testWidgets(
      'Ctrl Backspace does not delete and only the Delete button or Cmd Backspace does',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await tester.sendKeyEvent(
          LogicalKeyboardKey.backspace,
          platform: 'macos',
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await r.land();

        expect(r.canvas.deletes, isEmpty);
        expect(r.deleteDialog, findsOneWidget);
      },
    );

    testWidgets('the Cancel focus ring draws only while Cancel has focus', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.openDelete(W370.weekly);

      expect(r.focusIsOn(r.deleteCancel), isTrue);
      expect(
        _wi370Ring(_wi370Decoration(tester, r.deleteCancel)),
        isTrue,
        reason: 'ring while focused',
      );
      expect(
        _wi370Decoration(tester, r.deleteCancel).boxShadow,
        hasLength(2),
        reason: 'accent spread 4 over surface2 spread 2',
      );
      expect(
        _wi370Decoration(tester, r.deleteConfirm).boxShadow,
        isNull,
        reason: 'only Cancel is the default',
      );

      await r.press(LogicalKeyboardKey.tab);

      expect(r.focusIsOn(r.deleteConfirm), isTrue, reason: 'Tab moves on');
      expect(
        _wi370Ring(_wi370Decoration(tester, r.deleteCancel)),
        isFalse,
        reason: 'ring gone once Cancel loses focus',
      );
      expect(_wi370Decoration(tester, r.deleteCancel).boxShadow, isNull);
    });

    testWidgets('the rename dialog Cancel never draws the focus ring', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.weekly);
      await r.press(LogicalKeyboardKey.tab);

      expect(r.focusIsOn(r.renameCancel), isTrue);
      expect(_wi370Decoration(tester, r.renameCancel).boxShadow, isNull);
    });
  });

  group('row menu contracts', () {
    testWidgets(
      'hovering a menu item fills it with surface4 and leaving drops the fill',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.weekly);
        expect(
          _wi370Decoration(tester, r.menuRename).color,
          isNull,
          reason: 'idle',
        );
        expect(_wi370Decoration(tester, r.menuDelete).color, isNull);

        final mouse = await _wi370Mouse(tester, tester.getCenter(r.menuDelete));
        expect(_wi370Decoration(tester, r.menuDelete).color, OmColors.surface4);
        expect(_wi370Decoration(tester, r.menuRename).color, isNull);

        await mouse.moveTo(tester.getCenter(r.menuRename));
        await tester.pump();
        expect(_wi370Decoration(tester, r.menuRename).color, OmColors.surface4);
        expect(
          _wi370Decoration(tester, r.menuDelete).color,
          isNull,
          reason: 'left Delete',
        );

        await mouse.moveTo(const Offset(700, 500));
        await tester.pump();
        expect(_wi370Decoration(tester, r.menuRename).color, isNull);
      },
    );

    testWidgets(
      'a click outside the row menu closes it without a dialog or a tab',
      (tester) async {
        final r = await pumpWi370(tester, tabs: const [NoteTab(W370.note)]);
        await r.rightClick(W370.q1);
        expect(r.menu, findsOneWidget);

        await tester.tapAt(
          const Offset(700, 500),
          kind: PointerDeviceKind.mouse,
        );
        await r.land();

        expect(r.menu, findsNothing);
        expect(r.renameDialog, findsNothing);
        expect(r.deleteDialog, findsNothing);
        expect(r.tabs.followed, isEmpty);
        expect(r.canvas.renames, isEmpty);
        expect(r.canvas.deletes, isEmpty);
      },
    );

    testWidgets(
      'the row menu opens for the row that was right-clicked and acts on that canvas',
      (tester) async {
        final r = await pumpWi370(tester);

        await r.openDelete(W370.reading);
        expect(
          r.textUnder(r.deleteDialog),
          contains('Delete canvas “Reading list”?'),
        );
        await r.tapKey(r.deleteCancel);

        await r.openRename(W370.q1);
        expect(r.fieldController.text, W370.q1Title);
      },
    );

    testWidgets(
      'the right-clicked row shows its title in fg0 while the menu is open and fg1 after',
      (tester) async {
        final r = await pumpWi370(tester);
        expect(
          _wi370TextColor(tester, r.rowFinder(W370.q1), W370.q1Title),
          OmColors.fg1,
        );

        await r.rightClick(W370.q1);
        expect(
          _wi370TextColor(tester, r.rowFinder(W370.q1), W370.q1Title),
          OmColors.fg0,
        );
        expect(
          _wi370TextColor(tester, r.rowFinder(W370.reading), W370.readingTitle),
          OmColors.fg1,
          reason: 'other rows keep fg1',
        );

        await r.escape();
        expect(
          _wi370TextColor(tester, r.rowFinder(W370.q1), W370.q1Title),
          OmColors.fg1,
        );
      },
    );

    testWidgets(
      'a hovered plain row keeps the surface3 fill and a right-clicked hovered row keeps surface4',
      (tester) async {
        final r = await pumpWi370(tester);
        final mouse = await _wi370Mouse(
          tester,
          tester.getCenter(r.rowFinder(W370.reading)),
        );
        expect(r.rowDecoration(W370.reading).color, OmColors.surface3);

        await mouse.moveTo(const Offset(700, 500));
        await tester.pump();
        expect(r.rowDecoration(W370.reading).color, Colors.transparent);

        await r.rightClick(W370.q1);
        expect(r.rowDecoration(W370.q1).color, OmColors.surface4);
      },
    );
  });
}
