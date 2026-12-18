// WI #374 (C4, Spec #349 R49, R66; design pack
// design/348-mind-maps/packs/374.md P7; lead ruling L-C4-1): the phone
// map's undo snackbar (Key `mobile-map-snackbar`, its Undo
// `mobile-map-snackbar-undo`), the map's own layer (no Scaffold).
//
// It shows for `MindMapAnimationConfig.snackbarDuration` (5 s, timed on the
// fake `clockProvider`) after every delete, move and fold step, whatever
// started it (the node menu's Delete, Move…, the sheet's Fold, a drop
// through the controller), read from A4's undo history; a new step's
// snackbar replaces the shown one. Texts per pack P7: `Deleted “X” and N
// nodes` (leaf `Deleted “X”`), `Moved “X”`, `Folded “X”` / `Unfolded “X”`.
// Its Undo undoes that step once.
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`):
// Eat & drink 2 (4 descendants), Time Out Market 2.1, See 3, Tram 28 3.0
// (a leaf with a note line), Sintra 4.0 (one child). Invented note text
// only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The default body without Eat & drink's branch.
String get _withoutEat => lisbonBody(ginjinha: false).replaceFirst(
  '- Eat & drink\n'
      '  - Pastéis de nata\n'
      '    - Manteigaria\n'
      '    - Belém bakery\n'
      '  - Time Out Market\n',
  '',
);

/// Deletes node [path] from its node menu.
Future<void> _deleteFromMenu(MobileMapRig rig, String path) async {
  await wi374OpenNodeMenu(rig, path);
  await rig.tapKey('mobile-map-node-delete');
}

void main() {
  holdFontFetches();

  group('AC4 delete', () {
    testWidgets(
      'Delete on Eat and drink removes its branch selects the central node and shows the delete snackbar',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _deleteFromMenu(rig, '2');

        expect(rig.byKey(wi374NodeMenu), findsNothing, reason: 'menu closes');
        expect(
          rig.ms().doc.central.children.map((n) => n.text),
          isNot(contains('Eat & drink')),
        );
        expect(rig.ms().selection, isEmpty, reason: 'the parent: central');
        expect(rig.byKey(wi374Snackbar), findsOneWidget);
        expect(wi374SnackbarTexts(rig), [
          'Deleted “Eat & drink” and 4 nodes',
          'Undo',
        ]);
        expect(rig.byKey(wi374SnackbarUndo), findsOneWidget);

        await rig.fireDebounce();
        expect(rig.patches().single['content_md'], _withoutEat);
        expect(rig.ms().undoLabel, 'Delete “Eat & drink”');
      },
      variant: _ios,
    );

    testWidgets('deleting the leaf Tram 28 shows Deleted Tram 28', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await _deleteFromMenu(rig, '3.0');
      expect(wi374SnackbarMessage(rig), 'Deleted “Tram 28”');
      expect(rig.ms().selection, [3], reason: 'the parent See');
      final see = rig.ms().doc.central.children[3];
      expect(see.children.map((n) => n.text), isNot(contains('Tram 28')));
    }, variant: _ios);

    testWidgets('deleting Sintra with one child shows and 1 node', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await _deleteFromMenu(rig, '4.0');
      expect(wi374SnackbarMessage(rig), 'Deleted “Sintra” and 1 node');
      expect(rig.ms().selection, [4], reason: 'the parent Day trips');
    }, variant: _ios);
  });

  group('AC5 snackbar Undo', () {
    testWidgets(
      'the snackbar Undo restores the deleted branch and the selection exactly once',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        // An earlier step a second Undo would take back.
        await rig.selectNode('3');
        await rig.tapFold();
        await rig.fireDebounce();
        expect(rig.ms().undoLabel, 'Fold “See”');

        await _deleteFromMenu(rig, '2');
        await rig.fireDebounce();
        expect(rig.byKey(wi374SnackbarUndo), findsOneWidget);

        wi374DoubleSemanticsTap(tester, wi374SnackbarUndo);
        await rig.settle();
        await rig.fireDebounce();

        expect(rig.ms().doc.central.children[2].text, 'Eat & drink');
        expect(rig.ms().doc.central.children[2].children.map((n) => n.text), [
          'Pastéis de nata',
          'Time Out Market',
        ]);
        expect(rig.ms().selection, [2], reason: 'the selection restored');
        expect(rig.ms().undoLabel, 'Fold “See”', reason: 'one step undone');
        expect(rig.ms().viewState.collapsed, contains(equals(['See'])));
        expect(rig.notes.notes[mobileMapId]!.body, lisbonBody(ginjinha: false));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a tap on the snackbar Undo undoes the delete', (tester) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await _deleteFromMenu(rig, '3.0');
      await rig.tapKey(wi374SnackbarUndo);
      await rig.fireDebounce();
      expect(rig.ms().doc.central.children[3].children.first.text, 'Tram 28');
      expect(rig.ms().canUndo, isFalse);
      expect(rig.ms().canRedo, isTrue);
    }, variant: _ios);
  });

  group('AC6 snackbar timing', () {
    testWidgets(
      'the snackbar still shows at 4.9 seconds and is gone at 5 seconds',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _deleteFromMenu(rig, '3.0');
        expect(rig.byKey(wi374Snackbar), findsOneWidget);

        await rig.advance(const Duration(milliseconds: 4900));
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: '4.9 s');

        await rig.advance(const Duration(milliseconds: 100));
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: '5 s');
      },
      variant: _ios,
    );

    testWidgets(
      'a fold made while the snackbar shows replaces it and restarts its 5 seconds',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _deleteFromMenu(rig, '3.0');
        expect(wi374SnackbarMessage(rig), 'Deleted “Tram 28”');
        await rig.advance(const Duration(seconds: 3));

        // See (now holding Belém Tower and Miradouros) is selected.
        expect(rig.ms().selection, [3]);
        await rig.tapFold();
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: 'replaced');
        expect(wi374SnackbarMessage(rig), 'Folded “See”');

        await rig.advance(const Duration(milliseconds: 2500));
        expect(
          wi374SnackbarMessage(rig),
          'Folded “See”',
          reason: '5.5 s after the delete, 2.5 s after the fold',
        );
        await rig.advance(const Duration(milliseconds: 2400));
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: '4.9 s');
        await rig.advance(const Duration(milliseconds: 100));
        expect(rig.byKey(wi374Snackbar), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('with the instant config the snackbar shows for no time', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await _deleteFromMenu(rig, '3.0');
      await rig.advance(Duration.zero);
      expect(rig.byKey(wi374Snackbar), findsNothing);
      expect(rig.ms().undoLabel, 'Delete “Tram 28”', reason: 'it deleted');
    }, variant: _ios);
  });

  group('AC7 snackbar for every move and fold step', () {
    testWidgets(
      'a move through the controller shows the snackbar with that step name',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        // A #375 drop runs a move through A4's controller.
        rig.map().run(const MoveTo([2, 1], [1], 0));
        await rig.settle();
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');
        expect(rig.byKey(wi374Snackbar), findsOneWidget);
        expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');
      },
      variant: _ios,
    );

    testWidgets(
      'a fold and an unfold from the sheet show Folded and Unfolded snackbars',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await rig.selectNode('3');
        await rig.tapFold();
        expect(wi374SnackbarMessage(rig), 'Folded “See”');
        await rig.tapFold();
        expect(wi374SnackbarMessage(rig), 'Unfolded “See”');
        expect(rig.byKey(wi374Snackbar), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'indent outdent and switch side through the controller each show the snackbar',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        rig.map().run(const Indent([2, 1]));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), contains('“Time Out Market”'));
        await rig.advance(const Duration(seconds: 6));
        expect(rig.byKey(wi374Snackbar), findsNothing);

        rig.map().run(const Outdent([2, 0, 2]));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), contains('“Time Out Market”'));
        await rig.advance(const Duration(seconds: 6));

        rig.map().run(const SetSide([2], MindMapSide.left));
        rig.map().run(const SetSide([2], MindMapSide.right));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), contains('“Eat & drink”'));
      },
      variant: _ios,
    );

    testWidgets(
      'a task or layout step shows no snackbar and leaves the shown one',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        rig.map().run(const ToggleTask([2, 1]));
        await rig.settle();
        expect(rig.ms().undoLabel, 'Make “Time Out Market” a task');
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'task');

        rig.map().run(const SetLayout(MindMapLayoutStyle.right));
        await rig.settle();
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'layout');

        rig.map().run(const MoveUp([2, 1]));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');
        rig.map().run(const ToggleTask([2, 0]));
        await rig.settle();
        expect(
          wi374SnackbarMessage(rig),
          'Moved “Time Out Market”',
          reason: 'a task step does not replace it',
        );
      },
      variant: _ios,
    );

    testWidgets('an undo shows no new snackbar', (tester) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      rig.map().run(const MoveUp([2, 1]));
      await rig.settle();
      expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: 'the move');
      await rig.advance(const Duration(seconds: 6));
      expect(rig.byKey(wi374Snackbar), findsNothing);
      rig.map().undo();
      await rig.settle();
      expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'undo');
    }, variant: _ios);
  });

  group('snackbar placement', () {
    testWidgets(
      'the snackbar is 366 by 48 at x12 and 9 above the selection sheet',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _deleteFromMenu(rig, '2');
        expect(rig.sheet, findsOneWidget, reason: 'central selected');
        final bar = tester.getRect(rig.byKey(wi374Snackbar));
        final sheetTop = tester.getRect(rig.sheet).top;
        expect(bar.left, closeTo(12, 0.5));
        expect(bar.width, closeTo(366, 0.5));
        expect(bar.height, closeTo(48, 0.5));
        expect(bar.bottom, closeTo(sheetTop - 9, 0.5));
        final undo = tester.getRect(rig.byKey(wi374SnackbarUndo));
        expect(undo.width, closeTo(76, 1), reason: 'tap area 76');
        expect(undo.height, closeTo(48, 1));
      },
      variant: _ios,
    );

    testWidgets(
      'with no selection sheet the snackbar shows 9 above the tab bar',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        rig.map().run(const MoveUp([2, 1]));
        rig.map().clearSelection();
        await rig.settle();
        expect(rig.sheet, findsNothing);
        expect(rig.byKey(wi374Snackbar), findsOneWidget);
        final bar = tester.getRect(rig.byKey(wi374Snackbar));
        final tabs = tester.getRect(find.byType(MobileTabBar));
        expect(bar.bottom, closeTo(tabs.top - 9, 0.5));
        expect(bar.left, closeTo(12, 0.5));
      },
      variant: _ios,
    );
  });

  group('AC22 snackbar Undo is a VoiceOver leaf button', () {
    testWidgets(
      'the snackbar Undo is one VoiceOver button with its label and no child nodes',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await _deleteFromMenu(rig, '3.0');
        wi374ExpectLeafButton(tester, wi374SnackbarUndo, 'Undo');
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
