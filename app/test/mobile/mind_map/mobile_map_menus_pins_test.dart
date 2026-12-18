// WI #374 (C4, Spec #349 R24, R43, R46, R49, R64, R66, R68): contracts of the
// phone map menus, Move…, Link… picker and undo snackbar that the AC tests do
// not reach: a read-only note, text the Link… and Turn into note rows refuse,
// the same-frame guards of the menus, Back on Move…, a redo and a stale
// snackbar Undo, ⌘L's refusals, and the picker's keyboard and moved-node
// paths. Pinned from the diff, site by site.
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`).
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileEditorReadOnlyProvider;
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The note is read only (deleted elsewhere, D22).
final _readOnly = mobileEditorReadOnlyProvider.overrideWith(
  (ref, noteId) => noteId == mobileMapId,
);

const _linkBody =
    '- Where to stay\n'
    '  - lisbon stays\n'
    '  - Book by Friday\n'
    '  - see [[Lisbon trip]] later\n'
    '  - left|right\n';

const _tripId = '01M7C4TRIP0000000000000374';

/// Pumps [_linkBody] with the `Lisbon trip` and `Lisbon stays` notes loaded.
Future<MobileMapRig> _pumpLink(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  List<Override> overrides = const [],
  String body = _linkBody,
}) async {
  final rig = await pumpMobileMap(
    tester,
    body: body,
    size: size,
    open: false,
    overrides: overrides,
  );
  rig.notes.seed(
    id: _tripId,
    title: 'Lisbon trip',
    body: 'Tram, tiles and custard tarts.\n',
  );
  rig.container.read(vaultRevisionProvider.notifier).state++;
  await rig.settle();
  await rig.openMap();
  return rig;
}

Future<void> _cmdL(WidgetTester tester, MobileMapRig rig) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await rig.settle();
}

Finder get _pickerField => find.byKey(const Key('mobile-map-link-field'));

void main() {
  holdFontFetches();

  group('AC1 node menu on a read-only note', () {
    testWidgets(
      'on a read only note every node menu row is disabled and the node offers no custom actions',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester, overrides: [_readOnly]);
        rig.map().run(const MoveUp([2, 1]));
        rig.map().run(const ToggleTask([2, 0]));
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isTrue, reason: 'precondition');
        expect(rig.ms().canRedo, isTrue, reason: 'precondition');

        await wi374OpenNodeMenu(rig, '2.0');
        for (final key in wi374NodeRows) {
          expect(wi374Enabled(tester, key), isFalse, reason: key);
        }
        await wi374TapAnyway(tester, 'mobile-map-node-delete');
        expect(
          rig.ms().undoLabel,
          isNot(startsWith('Delete')),
          reason: 'a tap on a disabled Delete does nothing',
        );
        expect(wi374CustomActions(tester, '2.0'), isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'on a read only note the map menu Undo Redo and Delete are disabled and Find stays enabled',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester, overrides: [_readOnly]);
        rig.map().run(const MoveUp([2, 1]));
        rig.map().run(const ToggleTask([2, 0]));
        rig.map().undo();
        await rig.settle();

        await wi374OpenMapMenu(rig);
        for (final key in [
          'mobile-map-menu-undo',
          'mobile-map-menu-redo',
          'mobile-map-menu-delete',
        ]) {
          expect(wi374Enabled(tester, key), isFalse, reason: key);
        }
        for (final key in [
          'mobile-map-menu-find',
          'mobile-map-menu-text',
          'mobile-map-menu-fit',
          'mobile-map-menu-png',
          'mobile-map-menu-pdf',
        ]) {
          expect(wi374Enabled(tester, key), isTrue, reason: key);
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC1 node menu rows refuse what a link cannot hold', () {
    testWidgets(
      'Link is disabled on text holding brackets and Turn into note on a pipe or a link',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _pumpLink(tester);

        await wi374OpenNodeMenu(rig, '0.0');
        expect(wi374Enabled(tester, 'mobile-map-node-link'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-node-turn'), isTrue);

        await tester.tapAt(const Offset(20, 60));
        await rig.settle();
        rig.map().select(const [0, 2]);
        await rig.settle();
        await wi374ReopenNodeMenu(rig);
        expect(
          wi374Enabled(tester, 'mobile-map-node-link'),
          isFalse,
          reason: 'text holding [[ ]]',
        );
        expect(
          wi374Enabled(tester, 'mobile-map-node-turn'),
          isFalse,
          reason: 'it holds a link already',
        );
        await tester.tapAt(const Offset(20, 60));
        await rig.settle();

        rig.map().select(const [0, 3]);
        await rig.settle();
        await wi374ReopenNodeMenu(rig);
        expect(wi374Enabled(tester, 'mobile-map-node-link'), isTrue);
        expect(
          wi374Enabled(tester, 'mobile-map-node-turn'),
          isFalse,
          reason: 'a pipe cannot title a note [[…]] reaches',
        );
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC4 delete', () {
    testWidgets('deleting the leaf Tram 28 selects its parent See', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await wi374OpenNodeMenu(rig, '3.0');
      await rig.tapKey('mobile-map-node-delete');
      expect(rig.ms().selection, [3]);
      expect(rig.byKey(wi374NodeMenu), findsNothing);
    }, variant: _ios);

    testWidgets('two semantics taps on Delete in one frame delete once', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await wi374OpenNodeMenu(rig, '3.0');
      wi374DoubleSemanticsTap(tester, 'mobile-map-node-delete');
      await rig.settle();
      expect(rig.ms().undoLabel, 'Delete “Tram 28”');
      rig.map().undo();
      await rig.settle();
      expect(rig.ms().canUndo, isFalse, reason: 'one undo step in all');
      semantics.dispose();
    }, variant: _ios);

    testWidgets('two semantics taps on the sheet more open one node menu', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('2.0');
      wi374DoubleSemanticsTap(tester, 'mobile-map-sheet-more');
      await rig.settle();
      expect(rig.byKey(wi374NodeMenu), findsOneWidget);
      await tester.tapAt(const Offset(20, 60));
      await rig.settle();
      expect(rig.byKey(wi374NodeMenu), findsNothing, reason: 'one menu only');
      semantics.dispose();
    }, variant: _ios);
  });

  group('AC8 Move back', () {
    testWidgets(
      'Back on the Move sheet reopens the node menu of the same node',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMove(rig, '2.1');
        await tester.tap(
          find
              .descendant(
                of: rig.byKey('mobile-map-move'),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        await rig.settle();

        expect(rig.byKey('mobile-map-move-up'), findsNothing);
        expect(rig.byKey(wi374NodeMenu), findsOneWidget);
        expect(
          wi374Texts(rig, wi374NodeMenu),
          contains('Time Out Market'),
          reason: 'the node menu of the same node',
        );
        expect(rig.ms().canUndo, isFalse, reason: 'back moves nothing');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC7 snackbar follows the undo history', () {
    testWidgets('a redo shows no snackbar', (tester) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      rig.map().run(const MoveUp([2, 1]));
      await rig.settle();
      await rig.advance(const Duration(seconds: 6));
      rig.map().undo();
      await rig.settle();
      // The phone redoes through its Redo rows (L-C4-Q3): the snackbar
      // cannot tell a redo from a repeat of the step by A4's state alone.
      await wi374OpenMapMenu(rig);
      await rig.tapKey('mobile-map-menu-redo');
      await rig.settle();
      expect(rig.ms().undoLabel, 'Move “Time Out Market”');
      expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'a redo');
    }, variant: _ios);

    testWidgets('a redo from the node menu shows no snackbar', (tester) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      rig.map().run(const MoveUp([2, 1]));
      await rig.settle();
      await rig.advance(const Duration(seconds: 6));
      rig.map().undo();
      await rig.settle();
      await rig.selectNode('2.0');
      await wi374ReopenNodeMenu(rig);
      await rig.tapKey('mobile-map-node-redo');
      await rig.settle();
      expect(rig.ms().undoLabel, 'Move “Time Out Market”');
      expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'a redo');
    }, variant: _ios);

    testWidgets(
      'the same delete made again after the snackbar Undo shows the snackbar again',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await wi374OpenNodeMenu(rig, '3.0');
        await rig.tapKey('mobile-map-node-delete');
        expect(wi374SnackbarMessage(rig), 'Deleted “Tram 28”');
        await rig.tapKey(wi374SnackbarUndo);
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'undone');
        expect(rig.ms().canRedo, isTrue, reason: 'a redo is pending');

        await wi374OpenNodeMenu(rig, '3.0');
        await rig.tapKey('mobile-map-node-delete');
        expect(rig.ms().canRedo, isFalse, reason: 'a new step');
        expect(
          wi374SnackbarMessage(rig),
          'Deleted “Tram 28”',
          reason: 'a repeat of the undone step is a new step, not a redo',
        );
        expect(rig.byKey(wi374SnackbarUndo), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'the same fold made again after an Undo from the menu shows the Folded snackbar again',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await rig.selectNode('3');
        await rig.tapKey('mobile-map-sheet-fold');
        expect(wi374SnackbarMessage(rig), 'Folded “See”');
        await rig.advance(const Duration(seconds: 6));
        expect(rig.byKey(wi374Snackbar), findsNothing);

        await wi374ReopenNodeMenu(rig);
        await rig.tapKey('mobile-map-node-undo');
        expect(rig.ms().canRedo, isTrue);
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'an undo');

        await rig.tapKey('mobile-map-sheet-fold');
        expect(rig.ms().canRedo, isFalse, reason: 'a new step');
        expect(wi374SnackbarMessage(rig), 'Folded “See”');
      },
      variant: _ios,
    );

    testWidgets('a new move after an undo shows its snackbar again', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      rig.map().run(const MoveUp([2, 1]));
      await rig.settle();
      await rig.advance(const Duration(seconds: 6));
      rig.map().undo();
      await rig.settle();
      rig.map().run(const MoveDown([2, 0]));
      await rig.settle();
      expect(wi374SnackbarMessage(rig), 'Moved “Pastéis de nata”');
    }, variant: _ios);

    testWidgets(
      'the snackbar Undo after a later task step hides itself and undoes nothing',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        rig.map().run(const MoveUp([2, 1]));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');
        rig.map().run(const ToggleTask([2, 0]));
        await rig.settle();
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: 'it stays');

        await rig.tapKey(wi374SnackbarUndo);
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'hidden');
        expect(
          rig.ms().undoLabel,
          'Make “Time Out Market” a task',
          reason: 'the task step is the top one, still done',
        );
        expect(rig.ms().redoLabel, isNull, reason: 'nothing was undone');
      },
      variant: _ios,
    );

    testWidgets(
      'the snackbar Undo after its step was undone from the menu leaves an earlier step with the same label',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        rig.map().run(const MoveUp([2, 1]));
        await rig.settle();
        rig.map().run(const MoveDown([2, 0]));
        await rig.settle();
        expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');

        // The map menu's Undo takes back the move down; the snackbar stays
        // and both steps are named `Move “Time Out Market”`.
        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-undo');
        await rig.settle();
        final eat = rig.ms().doc.central.children[2];
        expect(eat.children.map((n) => n.text), [
          'Time Out Market',
          'Pastéis de nata',
        ]);
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: 'it stays');

        await rig.tapKey(wi374SnackbarUndo);
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'hidden');
        final after = rig.ms().doc.central.children[2];
        expect(after.children.map((n) => n.text), [
          'Time Out Market',
          'Pastéis de nata',
        ], reason: 'the earlier move stays: the snackbar never showed it');
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');
        expect(rig.ms().redoLabel, 'Move “Time Out Market”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'two steps in all');
      },
      variant: _ios,
    );

    testWidgets('the snackbar message is a live region', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      rig.map().run(const MoveUp([2, 1]));
      await rig.settle();
      final message = find.descendant(
        of: rig.byKey(wi374Snackbar),
        matching: find.bySemanticsLabel('Moved “Time Out Market”'),
      );
      expect(message, findsOneWidget);
      expect(
        tester
            .getSemantics(message)
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isTrue,
        reason: 'VoiceOver announces the snackbar',
      );
      semantics.dispose();
    }, variant: _ios);
  });

  group('AC13 Link picker', () {
    testWidgets(
      'Return in the picker field chooses the first match and links the node',
      (tester) async {
        final rig = await _pumpLink(tester);
        await wi374OpenNodeMenu(rig, '0.0');
        await rig.tapKey('mobile-map-node-link');
        expect(_pickerField, findsOneWidget);

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await rig.settle();
        expect(_pickerField, findsNothing, reason: 'closed');
        expect(
          rig.ms().doc.central.children[0].children[0].text,
          '[[Lisbon stays]]',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'Return with no matching note changes nothing and keeps the picker',
      (tester) async {
        final rig = await _pumpLink(tester);
        await wi374OpenNodeMenu(rig, '0.0');
        await rig.tapKey('mobile-map-node-link');
        await tester.enterText(find.byType(EditableText).hitTestable(), 'zzzz');
        await rig.settle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await rig.settle();
        expect(_pickerField, findsOneWidget, reason: 'still open');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets('the node moved while the picker showed is the one linked', (
      tester,
    ) async {
      final rig = await _pumpLink(tester);
      await wi374OpenNodeMenu(rig, '0.0');
      await rig.tapKey('mobile-map-node-link');
      rig.map().run(const MoveDown([0, 0]));
      await rig.settle();
      expect(rig.ms().doc.central.children[0].children[1].text, 'lisbon stays');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await rig.settle();
      final kids = rig.ms().doc.central.children[0].children;
      expect(kids[1].text, '[[Lisbon stays]]', reason: 'followed its text');
      expect(kids[0].text, 'Book by Friday', reason: 'the other is as it was');
    }, variant: _ios);

    testWidgets(
      'Link on the second of two siblings with the same text links that sibling',
      (tester) async {
        final rig = await _pumpLink(
          tester,
          body:
              '- Where to stay\n'
              '  - lisbon stays\n'
              '  - lisbon stays\n'
              '  - Book by Friday\n',
        );
        await wi374OpenNodeMenu(rig, '0.1');
        await rig.tapKey('mobile-map-node-link');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await rig.settle();
        final kids = rig.ms().doc.central.children[0].children;
        expect(kids[1].text, '[[Lisbon stays]]', reason: 'the chosen sibling');
        expect(kids[0].text, 'lisbon stays', reason: 'the first is as it was');
      },
      variant: _ios,
    );

    testWidgets('a node deleted while the picker showed links nothing', (
      tester,
    ) async {
      final rig = await _pumpLink(tester);
      await wi374OpenNodeMenu(rig, '0.0');
      await rig.tapKey('mobile-map-node-link');
      rig.map().run(const Delete([0, 0]));
      await rig.settle();

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await rig.settle();
      expect(rig.ms().undoLabel, 'Delete “lisbon stays”', reason: 'no Link');
    }, variant: _ios);
  });

  group('AC13 Cmd L refusals', () {
    testWidgets('Cmd L with the central node selected opens no picker', (
      tester,
    ) async {
      final rig = await _pumpLink(tester, size: MobileSize.iPad);
      rig.map().select(const []);
      await rig.settle();
      await _cmdL(tester, rig);
      expect(_pickerField, findsNothing);
    }, variant: _ios);

    testWidgets('Cmd L with nothing selected opens no picker', (tester) async {
      final rig = await _pumpLink(tester, size: MobileSize.iPad);
      expect(rig.ms().selection, isNull);
      await _cmdL(tester, rig);
      expect(_pickerField, findsNothing);
    }, variant: _ios);

    testWidgets('Cmd L while a node is being edited opens no picker', (
      tester,
    ) async {
      final rig = await _pumpLink(tester, size: MobileSize.iPad);
      await rig.selectNode('0.0');
      rig.map().startEdit();
      await rig.settle();
      expect(rig.ms().editing, isNotNull, reason: 'precondition');
      await _cmdL(tester, rig);
      expect(_pickerField, findsNothing);
    }, variant: _ios);

    testWidgets('Cmd L on text holding brackets opens no picker', (
      tester,
    ) async {
      final rig = await _pumpLink(tester, size: MobileSize.iPad);
      // A tap on a link chip opens the linked note (D14): select through
      // the controller.
      rig.map().select(const [0, 2]);
      await rig.settle();
      expect(rig.ms().selection, [0, 2], reason: 'precondition');
      await _cmdL(tester, rig);
      expect(_pickerField, findsNothing, reason: 'Link… refuses the text too');
    }, variant: _ios);

    testWidgets('Cmd L opens exactly one picker for the selected node', (
      tester,
    ) async {
      final rig = await _pumpLink(tester, size: MobileSize.iPad);
      await rig.selectNode('0.0');
      await _cmdL(tester, rig);
      expect(_pickerField, findsOneWidget);
      await _cmdL(tester, rig);
      expect(_pickerField, findsOneWidget, reason: 'a second Cmd L adds none');
      await tester.tapAt(const Offset(20, 60));
      await rig.settle();
      expect(_pickerField, findsNothing, reason: 'one picker, now closed');
    }, variant: _ios);

    testWidgets('Cmd L on a read only note opens no picker', (tester) async {
      final rig = await _pumpLink(
        tester,
        size: MobileSize.iPad,
        overrides: [_readOnly],
      );
      await rig.selectNode('0.0');
      await _cmdL(tester, rig);
      expect(_pickerField, findsNothing);
    }, variant: _ios);
  });

  group('mutation batch 2: menus under reduced motion', () {
    // The opacity of the menu's fade right after the frame that opens it.
    Future<double> openFadeOpacity(
      MobileMapRig rig,
      String openerKey,
      String menuKey,
    ) async {
      final tester = rig.tester;
      await tester.tap(find.byKey(Key(openerKey)).hitTestable());
      await tester.pump();
      final fade = find.ancestor(
        of: find.byKey(Key(menuKey)),
        matching: find.byType(FadeTransition),
      );
      expect(fade, findsWidgets, reason: '$menuKey shows in a fade route');
      return tester.widget<FadeTransition>(fade.first).opacity.value;
    }

    for (final (name, reduce, disable) in [
      ('Reduce Motion alone', true, false),
      ('the animations-off flag alone', false, true),
      ('both flags', true, true),
    ]) {
      testWidgets('with $name the map menu shows at once, with no fade', (
        tester,
      ) async {
        final rig = await pumpMobileMap(
          tester,
          reduceMotion: reduce,
          disableAnimations: disable,
          animation: wi374Animation,
        );
        final opacity = await openFadeOpacity(
          rig,
          'mobile-map-more',
          wi374MapMenu,
        );
        expect(opacity, 1.0, reason: 'no fade under reduced motion');
      }, variant: _ios);

      testWidgets('with $name the node menu shows at once, with no fade', (
        tester,
      ) async {
        final rig = await pumpMobileMap(
          tester,
          reduceMotion: reduce,
          disableAnimations: disable,
          animation: wi374Animation,
        );
        await rig.selectNode('3.0');
        final opacity = await openFadeOpacity(
          rig,
          'mobile-map-sheet-more',
          wi374NodeMenu,
        );
        expect(opacity, 1.0, reason: 'no fade under reduced motion');
      }, variant: _ios);
    }

    testWidgets('with neither flag the map menu fades in', (tester) async {
      final rig = await pumpMobileMap(
        tester,
        reduceMotion: false,
        animation: wi374Animation,
      );
      final opacity = await openFadeOpacity(
        rig,
        'mobile-map-more',
        wi374MapMenu,
      );
      expect(opacity, lessThan(1.0), reason: 'the 150 ms fade has begun');
    }, variant: _ios);
  });
}
