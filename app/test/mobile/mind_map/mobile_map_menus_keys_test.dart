// WI #374 (C4, Spec #349 R24, R49, R64, R68; rulings L-C4-Q2, L-C4-Q3): an
// iPad's hardware keyboard on the phone map with #373's key map mounted.
// #374's one key Action (`MobileMapKeyAction`) sits nearer the focus than
// #373's: Cmd L opens the Link… picker exactly once, Cmd Shift Z redoes
// through the snackbar so a redo shows no step snackbar, and every other key
// still reaches #373's key map. Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_link_picker.dart'
    show MobileMapKeyAction;
import 'package:open_memex_app/src/widgets/mind_map/mind_map_key_map.dart'
    show MindMapKeyAction, MindMapKeyIntent;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _z = LogicalKeyboardKey.keyZ;

Finder get _pickerField => find.byKey(const Key('mobile-map-link-field'));

/// Presses [key] with Cmd (and Shift when [shift]) held, then settles.
Future<void> _cmd(
  MobileMapRig rig,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  final t = rig.tester;
  await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyEvent(key);
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await rig.settle();
}

/// A key map Action above the map that enables every intent and does not
/// consume the key (a later layer's `DoNothingAction(consumesKey: false)`).
class _Wi374LetGoAction extends Action<MindMapKeyIntent> {
  @override
  bool isEnabled(MindMapKeyIntent intent) => true;

  @override
  bool consumesKey(MindMapKeyIntent intent) => false;

  @override
  Object? invoke(MindMapKeyIntent intent) => null;
}

void main() {
  holdFontFetches();

  group('AC7 Cmd Shift Z through the snackbar', () {
    testWidgets(
      'on an iPad a delete then Cmd Z then Cmd Shift Z shows no snackbar for the redo',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          size: MobileSize.iPad,
          animation: wi374Animation,
        );
        await rig.selectNode('3.1');
        await rig.press(LogicalKeyboardKey.backspace);
        expect(wi374SnackbarMessage(rig), 'Deleted “Belém Tower”');
        await rig.advance(const Duration(seconds: 6));
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'timed out');

        await _cmd(rig, _z);
        expect(rig.textOf('3.1'), 'Belém Tower', reason: 'Cmd Z undid it');
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'an undo');
        expect(rig.ms().canRedo, isTrue);

        await _cmd(rig, _z, shift: true);

        expect(rig.nodeTexts(), isNot(contains('Belém Tower')));
        expect(rig.ms().canRedo, isFalse, reason: 'the redo ran');
        expect(
          rig.byKey(wi374Snackbar),
          findsNothing,
          reason: 'a redo from the keyboard shows no step snackbar',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'on an iPad a delete then Cmd Z then the same delete again shows the snackbar again',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          size: MobileSize.iPad,
          animation: wi374Animation,
        );
        await rig.selectNode('3.1');
        await rig.press(LogicalKeyboardKey.backspace);
        expect(wi374SnackbarMessage(rig), 'Deleted “Belém Tower”');
        await rig.advance(const Duration(seconds: 6));

        await _cmd(rig, _z);
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'an undo');
        rig.map().select(const [3, 1]);
        await rig.settle();
        await rig.press(LogicalKeyboardKey.backspace);

        expect(rig.ms().canRedo, isFalse, reason: 'a new step');
        expect(
          wi374SnackbarMessage(rig),
          'Deleted “Belém Tower”',
          reason: 'a repeat of the undone step is a new step, not a redo',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'on an iPad Cmd Shift Z with nothing to redo changes nothing and shows no snackbar',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          size: MobileSize.iPad,
          animation: wi374Animation,
        );
        await rig.selectNode('3.1');
        expect(rig.ms().canRedo, isFalse, reason: 'precondition');
        final before = rig.nodeTexts();

        await _cmd(rig, _z, shift: true);

        expect(rig.nodeTexts(), before);
        expect(rig.byKey(wi374Snackbar), findsNothing);
        expect(rig.ms().canUndo, isFalse, reason: 'no step was made');
      },
      variant: _ios,
    );
  });

  group('AC13 Cmd L beside #373 key map', () {
    testWidgets(
      'with the key map mounted Cmd L on a selected node opens one picker and Tab still adds a child',
      (tester) async {
        final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
        await rig.selectNode('2.0');

        await _cmd(rig, LogicalKeyboardKey.keyL);
        expect(_pickerField, findsOneWidget, reason: 'one picker');
        await tester.tapAt(const Offset(20, 60));
        await rig.settle();
        expect(_pickerField, findsNothing, reason: 'the one picker is closed');
        expect(rig.ms().selection, [2, 0], reason: 'the node stays selected');

        await rig.press(LogicalKeyboardKey.tab);
        expect(
          rig.editingKey,
          '2.0.2',
          reason: 'the Link action leaves #373 Tab alone',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'while the edit field has focus Cmd L opens no picker and the edit goes on',
      (tester) async {
        final rig = await pumpMobileMap(tester, size: MobileSize.iPad);
        await rig.editNode('2.0');
        await rig.type('Queue early');
        expect(rig.fieldFocused, isTrue, reason: 'precondition');

        await _cmd(rig, LogicalKeyboardKey.keyL);

        expect(_pickerField, findsNothing);
        expect(rig.editingKey, '2.0', reason: 'still editing');
        expect(rig.fieldFocused, isTrue);
        expect(rig.fieldText, 'Queue early', reason: 'the field is unchanged');
      },
      variant: _ios,
    );
  });

  group('mutation batch 2: which keys the phone key Action consumes', () {
    testWidgets(
      'the key Action consumes the link and redo keys itself and leaves the others to the key map above',
      (tester) async {
        late MobileMapKeyAction action;
        await tester.pumpWidget(
          Actions(
            actions: {MindMapKeyIntent: _Wi374LetGoAction()},
            child: Builder(
              builder: (above) {
                action = MobileMapKeyAction(
                  '01M7C4KEYS0000000000000374',
                  above: above,
                );
                return const SizedBox();
              },
            ),
          ),
        );

        expect(
          action.consumesKey(const MindMapKeyIntent(MindMapKeyAction.redo)),
          isTrue,
          reason: 'the redo key is the picker Action\'s own, whatever is above',
        );
        expect(
          action.consumesKey(const MindMapKeyIntent(MindMapKeyAction.link)),
          isTrue,
          reason: 'the link key is the picker Action\'s own',
        );
        expect(
          action.consumesKey(const MindMapKeyIntent(MindMapKeyAction.addChild)),
          isFalse,
          reason: 'any other key is as the key map above says (it lets go)',
        );
        expect(
          action.consumesKey(const MindMapKeyIntent(MindMapKeyAction.up)),
          isFalse,
        );
      },
    );
  });
}
