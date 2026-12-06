// WI #370 (B8, Spec #349 R84, R86; design pack 370, boards C3, C4, C5), fix
// round 1: the keyboard and screen-reader contracts of the canvas row menu
// and its two dialogs, and the row menu acting on the canvas that was
// right-clicked after the list reorders under it.
//
// - Every dialog button and menu item is a button: Return, the numpad Return
//   and Space press it while it has focus (the key never reaches the dialog's
//   own Return binding); a modifier held presses nothing; it is announced as
//   a button (disabled Rename as a disabled one); a focused non-default
//   button shows a 1 px accent outline drawn over it; a focused menu item
//   takes the surface4 fill.
// - `_CanvasRow` is keyed by canvas id, and `_openMenu` reads the callbacks
//   before it awaits the menu.
//
// Invented canvas titles only; no real vault.
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/semantics.dart' show SemanticsData;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/canvas_wi370.dart';

/// The first Container under [finder]: the button's or menu item's box.
Container _wi370Box(WidgetTester tester, Finder finder) => tester.widget(
  find.descendant(of: finder, matching: find.byType(Container)).first,
);

BoxDecoration _wi370Fill(WidgetTester tester, Finder finder) =>
    _wi370Box(tester, finder).decoration! as BoxDecoration;

/// The 1 px accent outline a focused non-default button draws over itself,
/// or null while it draws none.
BoxDecoration? _wi370Outline(WidgetTester tester, Finder finder) =>
    _wi370Box(tester, finder).foregroundDecoration as BoxDecoration?;

bool _wi370IsAccentOutline(BoxDecoration? d) {
  final border = d?.border;
  return border is Border &&
      border.top.color == OmColors.accent &&
      border.top.width == 1 &&
      border.left.color == OmColors.accent &&
      border.bottom.color == OmColors.accent &&
      border.right.color == OmColors.accent;
}

/// The semantics of the button a screen reader reads as [label]: a node
/// that is flagged a button and carries [label] itself, or null.
SemanticsData? _wi370ButtonNamed(WidgetTester tester, String label) {
  final nodes = find.semantics
      .byPredicate((node) {
        final data = node.getSemanticsData();
        return data.flagsCollection.isButton && data.label == label;
      })
      .evaluate()
      .toList();
  return nodes.isEmpty ? null : nodes.first.getSemanticsData();
}

/// Presses [key] with [modifier] held, then lets everything land.
Future<void> _wi370Chord(
  Wi370Rig r,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await r.tester.sendKeyDownEvent(modifier, platform: 'macos');
  await r.tester.sendKeyEvent(key, platform: 'macos');
  await r.tester.sendKeyUpEvent(modifier, platform: 'macos');
  await r.land();
}

void main() {
  group('delete confirm keyboard buttons', () {
    for (final (name, key) in [
      (
        'Tab to Delete then Return deletes the canvas with one deleteCanvas',
        LogicalKeyboardKey.enter,
      ),
      (
        'Tab to Delete then the numpad Return deletes the canvas with one deleteCanvas',
        LogicalKeyboardKey.numpadEnter,
      ),
      (
        'Tab to Delete then Space deletes the canvas with one deleteCanvas',
        LogicalKeyboardKey.space,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);
        final before = r.revision;
        expect(r.focusIsOn(r.deleteCancel), isTrue, reason: 'default');

        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.deleteConfirm), isTrue);
        await r.press(key);

        expect(r.canvas.deletes, [
          (canvasId: W370.weekly, expectedVersion: W370.weeklyVersion),
        ]);
        expect(r.deleteDialog, findsNothing);
        expect(r.revision, before + 1);
        expect(r.railIds, [W370.q1, W370.reading]);
      });
    }

    testWidgets(
      'Space on the default Cancel cancels the delete confirm and sends nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);

        await r.press(LogicalKeyboardKey.space);

        expect(r.deleteDialog, findsNothing);
        expect(r.canvas.deletes, isEmpty);
        expect(r.railIds, hasLength(3));
      },
    );

    testWidgets(
      'a modifier held with Return or Space on the focused Delete presses nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);
        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.deleteConfirm), isTrue);

        for (final modifier in [
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.metaLeft,
        ]) {
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.space,
          ]) {
            await _wi370Chord(r, modifier, key);
            expect(
              r.canvas.deletes,
              isEmpty,
              reason: '${modifier.keyLabel} + ${key.keyLabel}',
            );
            expect(r.deleteDialog, findsOneWidget);
          }
        }
      },
    );

    testWidgets(
      'the focused Delete draws a 1 px accent outline and Cancel with its ring draws none',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);

        expect(
          _wi370Outline(tester, r.deleteCancel),
          isNull,
          reason: 'the default button shows the ring, not the outline',
        );
        expect(
          _wi370Outline(tester, r.deleteConfirm),
          isNull,
          reason: 'unfocused',
        );

        await r.press(LogicalKeyboardKey.tab);

        expect(
          _wi370IsAccentOutline(_wi370Outline(tester, r.deleteConfirm)),
          isTrue,
          reason: 'focused Delete',
        );
        expect(
          _wi370Fill(tester, r.deleteConfirm).boxShadow,
          isNull,
          reason: 'the outline is not the ring',
        );
        expect(
          _wi370Outline(tester, r.deleteCancel),
          isNull,
          reason: 'Cancel lost focus',
        );
        expect(
          _wi370Outline(tester, r.deleteCancel),
          isNull,
          reason: 'and never draws the outline',
        );
      },
    );

    testWidgets(
      'both delete confirm buttons are announced as enabled buttons with their labels',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);

        for (final label in ['Cancel', 'Delete\n⌘⌫']) {
          final data = _wi370ButtonNamed(tester, label);
          expect(data, isNotNull, reason: 'a button labelled $label');
          expect(data!.flagsCollection.isEnabled, Tristate.isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        }
        handle.dispose();
      },
    );
  });

  group('rename dialog keyboard buttons', () {
    testWidgets(
      'Tab to Cancel then Return cancels the rename dialog and sends nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        await r.type('Weekly review 2');
        final before = r.revision;

        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.renameCancel), isTrue);
        await r.enter();

        expect(r.renameDialog, findsNothing);
        expect(r.canvas.renames, isEmpty, reason: 'Cancel is not Rename');
        expect(r.revision, before);
        expect(r.row(W370.weekly).title, W370.weeklyTitle);
      },
    );

    for (final (name, key) in [
      (
        'Tab to Cancel then the numpad Return cancels the rename dialog',
        LogicalKeyboardKey.numpadEnter,
      ),
      (
        'Tab to Cancel then Space cancels the rename dialog',
        LogicalKeyboardKey.space,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        await r.type('Weekly review 2');

        await r.press(LogicalKeyboardKey.tab);
        await r.press(key);

        expect(r.renameDialog, findsNothing);
        expect(r.canvas.renames, isEmpty);
      });
    }

    testWidgets(
      'Tab twice to Rename then Space or Return sends one renameCanvas',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        await r.type('Weekly review 2');
        await r.press(LogicalKeyboardKey.tab);
        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.renameConfirm), isTrue);

        await r.press(LogicalKeyboardKey.space);

        expect(r.canvas.renames, [
          (
            canvasId: W370.weekly,
            title: 'Weekly review 2',
            expectedVersion: W370.weeklyVersion,
          ),
        ]);
        expect(r.renameDialog, findsNothing);
      },
    );

    testWidgets('Space in the rename field types a space and sends nothing', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.weekly);
      await r.type('Weekly');

      await r.press(LogicalKeyboardKey.space);

      expect(r.renameDialog, findsOneWidget);
      expect(r.canvas.renames, isEmpty);
    });

    testWidgets(
      'a modifier held with Return on the focused Cancel presses nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.renameCancel), isTrue);

        await _wi370Chord(
          r,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.enter,
        );
        await _wi370Chord(
          r,
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.space,
        );

        expect(r.renameDialog, findsOneWidget);
        expect(r.canvas.renames, isEmpty);
      },
    );

    testWidgets(
      'the focused Cancel draws a 1 px accent outline and loses it with focus',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);
        await r.type('Weekly review 2');
        expect(
          _wi370Outline(tester, r.renameCancel),
          isNull,
          reason: 'unfocused',
        );
        expect(_wi370Outline(tester, r.renameConfirm), isNull);

        await r.press(LogicalKeyboardKey.tab);
        expect(
          _wi370IsAccentOutline(_wi370Outline(tester, r.renameCancel)),
          isTrue,
          reason: 'focused Cancel',
        );
        expect(_wi370Fill(tester, r.renameCancel).boxShadow, isNull);

        await r.press(LogicalKeyboardKey.tab);
        expect(r.focusIsOn(r.renameConfirm), isTrue);
        expect(
          _wi370Outline(tester, r.renameCancel),
          isNull,
          reason: 'moved on',
        );
        expect(
          _wi370IsAccentOutline(_wi370Outline(tester, r.renameConfirm)),
          isTrue,
          reason: 'focused Rename',
        );
      },
    );

    testWidgets(
      'Cancel and an enabled Rename are announced as enabled buttons and a disabled Rename as a disabled button',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await pumpWi370(tester);
        await r.openRename(W370.weekly);

        var cancel = _wi370ButtonNamed(tester, 'Cancel');
        expect(cancel, isNotNull, reason: 'Cancel is a button');
        expect(cancel!.flagsCollection.isEnabled, Tristate.isTrue);
        expect(cancel.hasAction(SemanticsAction.tap), isTrue);

        var rename = _wi370ButtonNamed(tester, 'Rename');
        expect(rename, isNotNull, reason: 'a disabled Rename is a button');
        expect(rename!.flagsCollection.isEnabled, Tristate.isFalse);
        expect(
          rename.hasAction(SemanticsAction.tap),
          isFalse,
          reason: 'nothing to press while the title is unchanged',
        );

        await r.type('Weekly review 2');
        rename = _wi370ButtonNamed(tester, 'Rename');
        expect(rename, isNotNull);
        expect(rename!.flagsCollection.isEnabled, Tristate.isTrue);
        expect(rename.hasAction(SemanticsAction.tap), isTrue);
        cancel = _wi370ButtonNamed(tester, 'Cancel');
        expect(cancel, isNotNull);
        handle.dispose();
      },
    );

    testWidgets('the disabled Rename takes no focus and Tab skips it', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.openRename(W370.weekly);

      await r.press(LogicalKeyboardKey.tab);
      expect(r.focusIsOn(r.renameCancel), isTrue);
      await r.press(LogicalKeyboardKey.tab);

      expect(r.focusIsOn(r.renameConfirm), isFalse);
      expect(_wi370Outline(tester, r.renameConfirm), isNull);
      await r.press(LogicalKeyboardKey.space);
      expect(r.canvas.renames, isEmpty);
    });
  });

  group('row menu keyboard items', () {
    testWidgets(
      'Tab into the row menu fills Rename with surface4 and Return opens the rename dialog',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);
        expect(_wi370Fill(tester, r.menuRename).color, isNull);
        expect(_wi370Fill(tester, r.menuDelete).color, isNull);

        await r.press(LogicalKeyboardKey.tab);

        expect(r.focusIsOn(r.menuRename), isTrue);
        expect(_wi370Fill(tester, r.menuRename).color, OmColors.surface4);
        expect(
          _wi370Fill(tester, r.menuDelete).color,
          isNull,
          reason: 'only the focused item is filled',
        );

        await r.enter();

        expect(r.menu, findsNothing);
        expect(r.renameDialog, findsOneWidget);
        expect(r.fieldController.text, W370.q1Title);
      },
    );

    testWidgets(
      'Tab twice to Delete fills it and Space opens the delete confirm for that canvas',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);

        await r.press(LogicalKeyboardKey.tab);
        await r.press(LogicalKeyboardKey.tab);

        expect(r.focusIsOn(r.menuDelete), isTrue);
        expect(_wi370Fill(tester, r.menuDelete).color, OmColors.surface4);
        expect(
          _wi370Fill(tester, r.menuRename).color,
          isNull,
          reason: 'Rename lost focus',
        );

        await r.press(LogicalKeyboardKey.space);

        expect(r.menu, findsNothing);
        expect(
          r.textUnder(r.deleteDialog),
          contains('Delete canvas “Q1 plans”?'),
        );
        expect(r.canvas.deletes, isEmpty, reason: 'only the confirm opened');
      },
    );

    testWidgets(
      'the numpad Return presses the focused menu item and a modifier does not',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);
        await r.press(LogicalKeyboardKey.tab);

        await _wi370Chord(
          r,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.enter,
        );
        expect(
          r.menu,
          findsOneWidget,
          reason: 'Shift + Return presses nothing',
        );
        expect(r.renameDialog, findsNothing);

        await r.press(LogicalKeyboardKey.numpadEnter);
        expect(r.menu, findsNothing);
        expect(r.renameDialog, findsOneWidget);
      },
    );

    testWidgets(
      'both row menu items are announced as enabled buttons with their labels',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);

        for (final label in ['Rename…', 'Delete…']) {
          final data = _wi370ButtonNamed(tester, label);
          expect(data, isNotNull, reason: 'a button labelled $label');
          expect(data!.flagsCollection.isEnabled, Tristate.isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        }
        handle.dispose();
      },
    );

    testWidgets('Esc still closes the row menu when an item has focus', (
      tester,
    ) async {
      final r = await pumpWi370(tester);
      await r.rightClick(W370.q1);
      await r.press(LogicalKeyboardKey.tab);

      await r.escape();

      expect(r.menu, findsNothing);
      expect(r.renameDialog, findsNothing);
      expect(r.deleteDialog, findsNothing);
    });
  });

  group('row menu after the canvas list reorders', () {
    /// Moves [id]'s canvas to the top of the canvas domain's list and bumps
    /// the vault revision, as the poller does when another writer touched it.
    Future<void> reorderToTop(Wi370Rig r, String id) async {
      final moved = r.canvas.canvases.firstWhere((c) => c.canvasId == id);
      r.canvas.canvases = [
        moved,
        for (final c in r.canvas.canvases)
          if (c.canvasId != id) c,
      ];
      r.container.read(vaultRevisionProvider.notifier).state++;
      await r.land();
    }

    testWidgets(
      'Delete after a reorder deletes the right-clicked canvas with its own version',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.weekly);
        expect(r.railIds, [W370.weekly, W370.q1, W370.reading]);

        await reorderToTop(r, W370.reading);
        expect(r.railIds, [
          W370.reading,
          W370.weekly,
          W370.q1,
        ], reason: 'the rail re-read under the open menu');
        await r.tapKey(r.menuDelete);

        expect(
          r.textUnder(r.deleteDialog),
          contains('Delete canvas “Weekly review”?'),
          reason: 'the confirm names the right-clicked canvas',
        );
        await r.cmdBackspace();
        expect(r.canvas.deletes, [
          (canvasId: W370.weekly, expectedVersion: W370.weeklyVersion),
        ]);
        expect(r.railIds, [W370.reading, W370.q1]);
      },
    );

    testWidgets(
      'Rename after a reorder renames the right-clicked canvas with its own version',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.weekly);

        await reorderToTop(r, W370.q1);
        await r.tapKey(r.menuRename);

        expect(r.fieldController.text, W370.weeklyTitle);
        await r.type('Weekly review 2');
        await r.enter();
        expect(r.canvas.renames, [
          (
            canvasId: W370.weekly,
            title: 'Weekly review 2',
            expectedVersion: W370.weeklyVersion,
          ),
        ]);
      },
    );

    testWidgets(
      'the open-menu highlight follows the right-clicked canvas to its new place',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);
        expect(r.rowDecoration(W370.q1).color, OmColors.surface4);

        await reorderToTop(r, W370.reading);

        expect(r.railIds.first, W370.reading);
        expect(r.rowDecoration(W370.q1).color, OmColors.surface4);
        expect(
          Wi370Rig.outlines(r.rowDecoration(W370.q1), OmColors.accentSoft),
          isTrue,
          reason: 'accentSoft outline stays on the right-clicked canvas',
        );
        expect(
          r.rowDecoration(W370.reading).color,
          Colors.transparent,
          reason: 'the canvas that took its slot is not highlighted',
        );
        expect(
          Wi370Rig.outlines(r.rowDecoration(W370.reading), OmColors.accentSoft),
          isFalse,
        );
        await r.escape();
        expect(r.rowDecoration(W370.q1).color, Colors.transparent);
      },
    );

    testWidgets(
      'a right-clicked canvas that moves to the top row still takes the pick and keeps its highlight',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);
        expect(r.railIds, [W370.weekly, W370.q1, W370.reading]);

        await reorderToTop(r, W370.q1);
        expect(r.railIds.first, W370.q1);
        expect(r.rowDecoration(W370.q1).color, OmColors.surface4);
        expect(
          r.rowDecoration(W370.reading).color,
          Colors.transparent,
          reason: 'only the right-clicked canvas is highlighted',
        );
        await r.tapKey(r.menuDelete);

        expect(
          r.textUnder(r.deleteDialog),
          contains('Delete canvas “Q1 plans”?'),
        );
        await r.cmdBackspace();
        expect(r.canvas.deletes, [
          (canvasId: W370.q1, expectedVersion: W370.q1Version),
        ]);
      },
    );

    testWidgets(
      'a canvas deleted elsewhere while its menu is open takes no pick and opens no dialog',
      (tester) async {
        final r = await pumpWi370(tester);
        await r.rightClick(W370.q1);

        r.canvas.canvases = [
          for (final c in r.canvas.canvases)
            if (c.canvasId != W370.q1) c,
        ];
        r.container.read(vaultRevisionProvider.notifier).state++;
        await r.land();
        expect(r.railIds, [W370.weekly, W370.reading]);
        await r.tapKey(r.menuDelete);

        expect(r.menu, findsNothing);
        expect(r.deleteDialog, findsNothing);
        expect(r.renameDialog, findsNothing);
        expect(r.canvas.deletes, isEmpty);
        expect(r.canvas.renames, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('merged button semantics keep the focus state', () {
    testWidgets(
      'the focus state sits on the merged button node of the focused button',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await pumpWi370(tester);
        await r.openDelete(W370.weekly);

        var cancel = _wi370ButtonNamed(tester, 'Cancel')!;
        var delete = _wi370ButtonNamed(tester, 'Delete\n⌘⌫')!;
        expect(cancel.flagsCollection.isFocused, Tristate.isTrue);
        expect(delete.flagsCollection.isFocused, Tristate.isFalse);

        await r.press(LogicalKeyboardKey.tab);

        cancel = _wi370ButtonNamed(tester, 'Cancel')!;
        delete = _wi370ButtonNamed(tester, 'Delete\n⌘⌫')!;
        expect(cancel.flagsCollection.isFocused, Tristate.isFalse);
        expect(delete.flagsCollection.isFocused, Tristate.isTrue);
        handle.dispose();
      },
    );
  });
}
