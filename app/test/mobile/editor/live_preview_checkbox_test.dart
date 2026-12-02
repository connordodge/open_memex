// WI #305 (Spec #299 Req 12; rulings D11, D13, D17): a task's checkbox in
// the live-preview editor. Its target (Key `mobile-editor-task-<line>`,
// at least 44x44, opaque) sits on the decoration layer over the field; a tap
// toggles `[ ]` and `[x]` as one write of the field's controller (so one
// content change and the debounced save), without moving the caret, giving
// the field focus or raising or lowering the keyboard. Two taps in one frame
// make one change; nothing happens while the note is loading or read-only.
// VoiceOver sees one checked-state node per task, labelled by its text.
//
// Every test pumps the real editor on Today through the live-preview rig
// (D11).
//
// Invented note text only.
import 'dart:ui' show CheckedState;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/wi305_list_decorations.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Three lines: a plain line, an open task on line 1 and a done task on
/// line 2.
const _person =
    'Shopping\n'
    '- [ ] Buy eggs\n'
    '- [x] Feed the starter\n'
    'Tail\n';

const _toggledOpen =
    'Shopping\n'
    '- [x] Buy eggs\n'
    '- [x] Feed the starter\n'
    'Tail\n';

const _toggledDone =
    'Shopping\n'
    '- [ ] Buy eggs\n'
    '- [ ] Feed the starter\n'
    'Tail\n';

/// The semantics nodes with a checked state labelled exactly [label].
List<SemanticsNode> _checkboxNodes(String label) => find.semantics
    .byPredicate((node) {
      final data = node.getSemanticsData();
      return data.label == label &&
          data.flagsCollection.isChecked != CheckedState.none;
    })
    .evaluate()
    .toList();

/// Taps the checkbox target of the task on 0-based [line].
Future<void> _tapTask(WidgetTester tester, int line) async {
  final target = find.byKey(wi305TaskKey(line));
  expect(target, findsOneWidget, reason: 'the checkbox of line $line');
  await tester.tap(target);
}

/// Where to tap the open task's checkbox (line 1): its target's centre while
/// it is drawn, else [recorded] (where it was drawn before).
Offset _taskPoint(WidgetTester tester, Offset recorded) {
  final target = find.byKey(wi305TaskKey(1));
  return target.evaluate().isEmpty ? recorded : tester.getCenter(target);
}

/// Presses Cmd+Z (the iPad hardware keyboard undo) on the focused field.
Future<void> _undo(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
}

void main() {
  holdFontFetches();

  group('AC5 a checkbox tap toggles the task as one edit', () {
    testWidgets(
      'with the keyboard up a checkbox tap toggles the task as one content change and leaves the caret focus and keyboard as they were',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 3);
        rig.contentChanges.clear();
        final insets = tester.view.viewInsets.bottom;
        expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard up');

        await _tapTask(tester, 1);
        await tester.pump();

        expect(rig.text(tester), _toggledOpen);
        expect(rig.contentChanges, [_toggledOpen], reason: 'one change');
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 3),
          reason: 'the caret stays',
        );
        expect(rig.focused(tester), isTrue, reason: 'focus stays');
        expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard up');
        expect(tester.view.viewInsets.bottom, insets);

        // And back: a done task opens again.
        await tester.pump(const Duration(milliseconds: 100));
        await _tapTask(tester, 2);
        await tester.pump();
        const both = 'Shopping\n- [x] Buy eggs\n- [ ] Feed the starter\nTail\n';
        expect(rig.text(tester), both);
        expect(rig.contentChanges, [_toggledOpen, both]);

        // Through the editor's debounced save, like typing.
        await rig.editor.advance(tester, wi305Debounce);
        expect(rig.editor.savedBodies(wi261TodayNote), [both]);
      },
      variant: _ios,
    );

    testWidgets(
      'with the keyboard down a checkbox tap toggles the task without giving the field focus or raising the keyboard',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        await rig.caret(tester, 5);
        await rig.unfocus(tester);
        await rig.editor.keyboardDown(tester);
        rig.contentChanges.clear();
        expect(rig.focused(tester), isFalse);

        await _tapTask(tester, 2);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(rig.text(tester), _toggledDone);
        expect(rig.contentChanges, [_toggledDone], reason: 'one change');
        expect(rig.focused(tester), isFalse, reason: 'no focus');
        expect(tester.testTextInput.isVisible, isFalse, reason: 'keyboard');
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 5),
          reason: 'the caret stays',
        );
      },
      variant: _ios,
    );
  });

  group('AC6 two taps in one frame', () {
    testWidgets('two checkbox taps in one frame make one content change', (
      tester,
    ) async {
      final rig = await pumpLivePreview(tester, person: _person);
      await rig.unfocus(tester);
      rig.contentChanges.clear();
      final target = find.byKey(wi305TaskKey(1));
      expect(target, findsOneWidget);

      // No frame between the two taps: the second sees the first's state.
      await tester.tap(target);
      await tester.tap(target);
      await tester.pump();

      expect(rig.text(tester), _toggledOpen);
      expect(rig.contentChanges, [_toggledOpen], reason: 'one change');

      // The next frame takes taps again.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(target);
      await tester.pump();
      expect(rig.text(tester), _person, reason: 'a later tap toggles back');
      expect(rig.contentChanges, [_toggledOpen, _person]);
    }, variant: _ios);
  });

  group('AC7 no toggle while loading or read only', () {
    testWidgets(
      'a checkbox tap does nothing while the controller holds no note',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        final target = find.byKey(wi305TaskKey(1));
        expect(target, findsOneWidget, reason: 'the checkbox is drawn');
        final recorded = tester.getCenter(target);
        rig.contentChanges.clear();

        final editor = rig.editor.read(editorControllerProvider.notifier);
        editor.loadNote(null);
        await tester.pump();
        await tester.pump();
        expect(editor.activeNoteId, isNull, reason: 'loading');
        expect(rig.text(tester), _person, reason: 'the field keeps its text');

        await tester.tapAt(_taskPoint(tester, recorded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(rig.text(tester), _person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a checkbox tap does nothing while the note is read only after it was deleted elsewhere',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        final target = find.byKey(wi305TaskKey(1));
        expect(target, findsOneWidget, reason: 'the checkbox is drawn');
        final recorded = tester.getCenter(target);
        rig.editor.read(mobileDeletedNotesProvider.notifier).state = {
          wi261TodayNote,
        };
        await settleMobile(tester);
        expect(
          rig.editor.read(mobileEditorReadOnlyProvider(wi261TodayNote)),
          isTrue,
        );
        rig.contentChanges.clear();

        await tester.tapAt(_taskPoint(tester, recorded));
        await tester.pump();
        await rig.editor.advance(tester, wi305Debounce);

        expect(rig.text(tester), _person);
        expect(rig.contentChanges, isEmpty);
        expect(rig.editor.patches(wi261TodayNote), isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC8 undo', () {
    testWidgets(
      'undo after a checkbox toggle restores the text from before it',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 3);
        // Let the undo history take the opening value.
        await tester.pump(const Duration(seconds: 1));
        rig.contentChanges.clear();

        await _tapTask(tester, 1);
        await tester.pump();
        expect(rig.text(tester), _toggledOpen);
        await tester.pump(const Duration(seconds: 1));

        await _undo(tester);

        expect(rig.text(tester), _person, reason: 'undo restores the text');
        expect(rig.contentChanges, [_toggledOpen, _person]);
      },
      variant: _ios,
    );
  });

  group('AC9 target key size and VoiceOver', () {
    testWidgets(
      'the checkbox target is at least 44 by 44 keyed by its line and a tap anywhere on it wins over caret placement',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _person);
        await rig.focusAt(tester, 3);
        rig.contentChanges.clear();

        expect(find.byKey(wi305TaskKey(0)), findsNothing, reason: 'plain');
        expect(find.byKey(wi305TaskKey(3)), findsNothing, reason: 'plain');
        final open = find.byKey(wi305TaskKey(1));
        final done = find.byKey(wi305TaskKey(2));
        expect(open, findsOneWidget);
        expect(done, findsOneWidget);
        for (final target in [open, done]) {
          final size = tester.getSize(target);
          expect(size.width, greaterThanOrEqualTo(44));
          expect(size.height, greaterThanOrEqualTo(44));
        }

        // A tap at the target's corners, over field text, toggles and
        // leaves the caret.
        final rect = tester.getRect(open);
        var expected = _person;
        for (final point in [
          rect.topLeft + const Offset(2, 2),
          rect.bottomRight - const Offset(2, 2),
          rect.topRight + const Offset(-2, 2),
        ]) {
          await tester.tapAt(point);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expected = expected == _person ? _toggledOpen : _person;
          expect(rig.text(tester), expected, reason: 'a tap at $point');
          expect(
            rig.editor.fieldSelection(tester),
            const TextSelection.collapsed(offset: 3),
            reason: 'no caret placement at $point',
          );
        }
        expect(rig.contentChanges, hasLength(3));
      },
      variant: _ios,
    );

    testWidgets(
      'VoiceOver sees one checkbox node per task labelled by its text with its checked state',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpLivePreview(tester, person: _person);
        await rig.unfocus(tester);
        rig.contentChanges.clear();

        final open = _checkboxNodes('Buy eggs');
        final done = _checkboxNodes('Feed the starter');
        expect(open, hasLength(1), reason: 'one node for the open task');
        expect(done, hasLength(1), reason: 'one node for the done task');
        expect(
          open.single.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isFalse,
        );
        expect(
          done.single.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isTrue,
        );
        for (final node in [open.single, done.single]) {
          expect(node.childrenCount, 0, reason: 'a leaf node');
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        }
        expect(
          find.semantics
              .byPredicate(
                (n) =>
                    n.getSemanticsData().flagsCollection.isChecked !=
                    CheckedState.none,
              )
              .evaluate(),
          hasLength(2),
          reason: 'no checkbox node for other lines',
        );

        // Activating the node toggles the task as a tap does.
        tester.semantics.performAction(
          find.semantics.byPredicate(
            (n) =>
                n.getSemanticsData().label == 'Buy eggs' &&
                n.getSemanticsData().flagsCollection.isChecked !=
                    CheckedState.none,
          ),
          SemanticsAction.tap,
        );
        await tester.pump();
        expect(rig.text(tester), _toggledOpen);
        expect(rig.contentChanges, [_toggledOpen]);
        expect(
          _checkboxNodes('Buy eggs').single
              .getSemanticsData()
              .flagsCollection
              .isChecked,
          CheckedState.isTrue,
          reason: 'the node follows the text',
        );
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
