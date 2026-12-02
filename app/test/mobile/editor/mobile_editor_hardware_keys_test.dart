// WI #308 (Spec #299 Req 19, rulings D10, D17): the iPad hardware keyboard
// in the mobile editor. A key layer around the field consumes only Tab,
// Shift-Tab and the focus intents they map to: Tab indents and Shift-Tab
// outdents the list items the caret or selection touches as one write of
// `indentLines` (the desktop's `indentListItems` rule), a held Tab repeats
// it, and outside list items the key does nothing. The press never moves
// the focus and never inserts a tab character: a key the framework leaves
// unhandled goes back to iOS, which types it into the field, so "handled"
// is what keeps the tab character out. Return, Backspace and the arrows
// pass through (iOS sends a hardware Return and Backspace as text input,
// Spec #296 TD2; the arrows are the field's own).
//
// Field texts are written as whole values to the field's controller (no
// input formatter runs on them), then the keys are sent as hardware key
// events. Content changes are counted on the editor controller's text.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart'
    show SegmentSelection;
import 'package:open_memex_app/src/mobile/editor/accessory_edits.dart'
    show indentLines;
import 'package:open_memex_app/src/mobile/editor/hardware_keys.dart'
    show mobileTabEdit;
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileBodyWithPerson;
import 'package:open_memex_app/src/mobile/editor/return_edits.dart'
    show returnEdit;
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart'
    show mobileDeletedNotesProvider;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// Three top-level bullets (invented text).
const _wi308Flat = '- Buy flour\n- Proof the dough\n- Bake at noon\n';

/// The second bullet nested under the first.
const _wi308Nested = '- Buy flour\n  - Proof the dough\n- Bake at noon\n';

/// Today's stored body with person section [person] (its footer kept).
String _wi308TodaySaved(String person) =>
    mobileBodyWithPerson(wi261TodayBody, person, isDaily: true);

/// The topic note's stored body with person section [person].
String _wi308TopicSaved(String person) => '$person$wi261TopicFooter';

Finder _wi308Editable(EditorRig rig) => find.descendant(
  of: rig.field,
  matching: find.byType(EditableText),
  matchRoot: true,
);

TextEditingController _wi308Controller(WidgetTester tester, EditorRig rig) =>
    tester.widget<EditableText>(_wi308Editable(rig)).controller;

/// The caret offset just after [needle] in [text].
int _wi308After(String text, String needle) {
  final at = text.indexOf(needle);
  expect(at, greaterThanOrEqualTo(0), reason: '"$needle" is in the text');
  return at + needle.length;
}

/// The field with a hardware keyboard (inset 0, focused) holding [text]
/// with [selection], the write itself saved and settled before counting.
Future<void> _wi308Hold(
  WidgetTester tester,
  EditorRig rig,
  String text,
  TextSelection selection,
) async {
  await rig.hardwareKeyboard(tester);
  _wi308Controller(tester, rig).value = TextEditingValue(
    text: text,
    selection: selection,
  );
  await tester.pump();
  await rig.advance(tester, _debounce);
  expect(rig.fieldText(tester), text);
  expect(rig.fieldSelection(tester), selection);
  expect(rig.fieldFocused(tester), isTrue, reason: 'the field has the focus');
}

/// What changes from now on: the editor controller's text and the field's.
class _Wi308Changes {
  final List<String> contents = [];
  final List<String> fieldTexts = [];
}

_Wi308Changes _wi308Record(WidgetTester tester, EditorRig rig) {
  final changes = _Wi308Changes();
  final sub = rig.container.listen(
    editorControllerProvider.select((s) => s.contentMd),
    (_, next) => changes.contents.add(next),
  );
  addTearDown(sub.close);
  final controller = _wi308Controller(tester, rig);
  var last = controller.text;
  void onField() {
    if (controller.text == last) return;
    last = controller.text;
    changes.fieldTexts.add(last);
  }

  controller.addListener(onField);
  addTearDown(() => controller.removeListener(onField));
  return changes;
}

/// Presses Tab (Shift-Tab with [shift]) on the hardware keyboard and lets
/// the frame land; true when the framework handled the key down.
Future<bool> _wi308Tab(WidgetTester tester, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  final handled = await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
  await tester.pump();
  return handled;
}

/// `indentLines` over [text] and [selection] (the oracle the AC names):
/// the text and selection after it, or null when it changes nothing.
(String, TextSelection)? _wi308Indent(
  String text,
  TextSelection selection, {
  bool outdent = false,
}) {
  final edit = indentLines(
    text,
    SegmentSelection(
      baseOffset: selection.baseOffset,
      extentOffset: selection.extentOffset,
    ),
    outdent: outdent,
  );
  if (edit == null) return null;
  final after = edit.selection!;
  return (
    edit.apply(text),
    TextSelection(
      baseOffset: after.baseOffset,
      extentOffset: after.extentOffset,
    ),
  );
}

/// The topic note open in the editor on [size] with a hardware keyboard.
Future<EditorRig> _wi308Topic(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPad,
}) async {
  final rig = await pumpEditorApp(tester, size: size);
  await rig.editTopic(tester);
  await rig.hardwareKeyboard(tester);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC1 Tab and Shift-Tab indent and outdent list items', () {
    testWidgets(
      'Tab with the caret in a list item indents it one level as exactly one content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Proof'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);
        final expected = _wi308Indent(_wi308Flat, caret);
        expect(expected?.$1, _wi308Nested, reason: 'fixture: one level');
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue, reason: 'Tab is consumed');

        expect(rig.fieldText(tester), expected!.$1);
        expect(rig.fieldSelection(tester), expected.$2);
        expect(changes.fieldTexts, [expected.$1], reason: 'one field value');
        expect(changes.contents, [
          _wi308TodaySaved(expected.$1),
        ], reason: 'exactly one content change');
        expect(rig.fieldFocused(tester), isTrue);
        await rig.advance(tester, _debounce);
        expect(
          rig.savedBodies(wi261TodayNote).last,
          _wi308TodaySaved(_wi308Nested),
        );
        expect(changes.contents, hasLength(1), reason: 'still one change');
      },
      variant: _ios,
    );

    testWidgets(
      'Shift-Tab with the caret in a nested list item outdents it as exactly one content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Nested, '- Proof the'),
        );
        await _wi308Hold(tester, rig, _wi308Nested, caret);
        final expected = _wi308Indent(_wi308Nested, caret, outdent: true);
        expect(expected?.$1, _wi308Flat, reason: 'fixture: one level out');
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester, shift: true), isTrue);

        expect(rig.fieldText(tester), expected!.$1);
        expect(rig.fieldSelection(tester), expected.$2);
        expect(changes.fieldTexts, [expected.$1]);
        expect(changes.contents, [_wi308TodaySaved(expected.$1)]);
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'Tab with a selection touching several list items indents all of them in one content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final selection = TextSelection(
          baseOffset: _wi308After(_wi308Flat, '- Pro'),
          extentOffset: _wi308After(_wi308Flat, '- Bake'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, selection);
        final expected = _wi308Indent(_wi308Flat, selection);
        expect(
          expected?.$1,
          '- Buy flour\n  - Proof the dough\n  - Bake at noon\n',
          reason: 'fixture: both touched items move',
        );
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue);

        expect(rig.fieldText(tester), expected!.$1);
        expect(rig.fieldSelection(tester), expected.$2);
        expect(changes.fieldTexts, [expected.$1], reason: 'one field value');
        expect(changes.contents, [_wi308TodaySaved(expected.$1)]);
      },
      variant: _ios,
    );

    testWidgets(
      'Shift-Tab with a selection touching several nested list items outdents all of them in one content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        const text = '- Buy flour\n  - Proof the dough\n  - Bake at noon\n';
        final selection = TextSelection(
          baseOffset: _wi308After(text, '- Bake'),
          extentOffset: _wi308After(text, '- Pro'),
        );
        await _wi308Hold(tester, rig, text, selection);
        final expected = _wi308Indent(text, selection, outdent: true);
        expect(expected?.$1, _wi308Flat, reason: 'fixture: both move out');
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester, shift: true), isTrue);

        expect(rig.fieldText(tester), expected!.$1);
        expect(rig.fieldSelection(tester), expected.$2);
        expect(changes.contents, [_wi308TodaySaved(expected.$1)]);
      },
      variant: _ios,
    );

    testWidgets(
      'Tab on a task item in the note editor indents it and saves the note once',
      (tester) async {
        final rig = await _wi308Topic(tester);
        const text =
            '## Feeding schedule\n'
            '- [ ] Feed at nine\n'
            '- [ ] Try the overnight levain\n';
        final caret = TextSelection.collapsed(
          offset: _wi308After(text, 'overnight'),
        );
        await _wi308Hold(tester, rig, text, caret);
        final expected = _wi308Indent(text, caret);
        expect(expected, isNotNull, reason: 'fixture: the task can indent');
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue);

        expect(rig.fieldText(tester), expected!.$1);
        expect(changes.contents, [_wi308TopicSaved(expected.$1)]);
        await rig.advance(tester, _debounce);
        expect(
          rig.savedBodies(wi261TopicNote).last,
          _wi308TopicSaved(expected.$1),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'Tab while the field composes makes no content change and keeps the focus',
      (tester) async {
        final rig = await _wi308Topic(tester);
        final caret = _wi308After(_wi308Flat, '- Proof');
        await _wi308Hold(
          tester,
          rig,
          _wi308Flat,
          TextSelection.collapsed(offset: caret),
        );
        await tester.showKeyboard(_wi308Editable(rig));
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: _wi308Flat,
            selection: TextSelection.collapsed(offset: caret),
            composing: TextRange(start: caret - 'Proof'.length, end: caret),
          ),
        );
        await tester.pump();
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue, reason: 'always consumed');

        expect(changes.contents, isEmpty, reason: 'no edit while composing');
        expect(rig.fieldText(tester), _wi308Flat);
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );
  });

  group('AC1 key layer contracts', () {
    testWidgets(
      'Tab in a read only editor is consumed and makes no content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Proof'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);
        expect(_wi308Indent(_wi308Flat, caret), isNotNull, reason: 'fixture');
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await tester.pump();
        await tester.pump();
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue, reason: 'still consumed');
        expect(await _wi308Tab(tester, shift: true), isTrue);

        expect(changes.fieldTexts, isEmpty, reason: 'no field write');
        expect(changes.contents, isEmpty, reason: 'no content change');
        expect(rig.fieldText(tester), _wi308Flat);
      },
      variant: _ios,
    );

    testWidgets(
      'Tab in an editor that holds no note is consumed and changes neither the field nor the content',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Proof'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);
        expect(_wi308Indent(_wi308Flat, caret), isNotNull, reason: 'fixture');
        final editor = rig.read(editorControllerProvider.notifier);
        editor.loadNote(null);
        await settleMobile(tester);
        expect(editor.activeNoteId, isNull);
        tester
            .widget<EditableText>(_wi308Editable(rig))
            .focusNode
            .requestFocus();
        await settleMobile(tester);
        expect(rig.fieldFocused(tester), isTrue, reason: 'loading, focused');
        final before = rig.fieldText(tester);
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue, reason: 'still consumed');
        expect(await _wi308Tab(tester, shift: true), isTrue);

        expect(changes.fieldTexts, isEmpty, reason: 'no field write');
        expect(changes.contents, isEmpty, reason: 'no content change');
        expect(rig.fieldText(tester), before);
      },
      variant: _ios,
    );

    testWidgets(
      'Control-Tab and Alt-Tab are not consumed and make no content change',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Proof'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);
        final changes = _wi308Record(tester, rig);

        for (final modifier in [
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.altLeft,
        ]) {
          await tester.sendKeyDownEvent(modifier);
          final handled = await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyUpEvent(modifier);
          await tester.pump();
          expect(handled, isFalse, reason: '${modifier.keyLabel}-Tab passes');
        }
        expect(changes.contents, isEmpty);
        expect(rig.fieldText(tester), _wi308Flat);
      },
      variant: _ios,
    );

    testWidgets('releasing Tab is not consumed and makes no content change', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
      final caret = TextSelection.collapsed(
        offset: _wi308After(_wi308Flat, '- Proof'),
      );
      await _wi308Hold(tester, rig, _wi308Flat, caret);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final afterDown = rig.fieldText(tester);
      final changes = _wi308Record(tester, rig);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      expect(changes.contents, isEmpty, reason: 'key up edits nothing');
      expect(rig.fieldText(tester), afterDown);
    }, variant: _ios);

    test('mobileTabEdit gives no edit for an invalid selection', () {
      expect(
        mobileTabEdit(const TextEditingValue(text: _wi308Flat), outdent: false),
        isNull,
      );
      expect(
        mobileTabEdit(
          const TextEditingValue(text: _wi308Nested),
          outdent: true,
        ),
        isNull,
      );
    });

    test('mobileTabEdit indents and outdents a value built at run time', () {
      final caret = TextSelection.collapsed(
        offset: _wi308After(_wi308Flat, '- Proof'),
      );
      final indented = mobileTabEdit(
        TextEditingValue(text: _wi308Flat, selection: caret),
        outdent: false,
      );
      expect(indented?.text, _wi308Nested);
      final back = mobileTabEdit(indented!, outdent: true);
      expect(back?.text, _wi308Flat);
      expect(back?.selection, caret);
    });
  });

  group('AC2 Tab never moves the focus or inserts a tab character', () {
    testWidgets(
      'Tab and Shift-Tab in the note editor keep the focus on the field and insert no tab character',
      (tester) async {
        final rig = await _wi308Topic(tester);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Bake'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);

        for (final shift in [false, true, false]) {
          final handled = await _wi308Tab(tester, shift: shift);
          final key = shift ? 'Shift-Tab' : 'Tab';
          expect(handled, isTrue, reason: '$key never goes back to iOS');
          expect(rig.fieldFocused(tester), isTrue, reason: '$key: focus');
          expect(rig.fieldText(tester), isNot(contains('\t')), reason: key);
        }
      },
      variant: _ios,
    );

    testWidgets(
      'Tab and Shift-Tab on iPhone in the note editor keep the focus on the field',
      (tester) async {
        final rig = await _wi308Topic(tester, size: MobileSize.iPhone);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Bake'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);

        expect(await _wi308Tab(tester), isTrue);
        expect(rig.fieldFocused(tester), isTrue, reason: 'after Tab');
        expect(await _wi308Tab(tester, shift: true), isTrue);
        expect(rig.fieldFocused(tester), isTrue, reason: 'after Shift-Tab');
        expect(rig.fieldText(tester), _wi308Flat, reason: 'in and out again');
      },
      variant: _ios,
    );

    testWidgets(
      'NextFocusIntent and PreviousFocusIntent from the editor field leave the focus on it',
      (tester) async {
        final rig = await _wi308Topic(tester);
        await _wi308Hold(
          tester,
          rig,
          _wi308Flat,
          const TextSelection.collapsed(offset: 3),
        );
        final changes = _wi308Record(tester, rig);

        for (final intent in const <Intent>[
          NextFocusIntent(),
          PreviousFocusIntent(),
        ]) {
          Actions.maybeInvoke(tester.element(_wi308Editable(rig)), intent);
          await tester.pump();
          await tester.pump();
          expect(rig.fieldFocused(tester), isTrue, reason: '$intent');
        }
        expect(
          changes.contents,
          isEmpty,
          reason: 'a focus intent edits nothing',
        );
      },
      variant: _ios,
    );
  });

  group('AC3 Tab outside list items does nothing', () {
    for (final (name, text, needle) in [
      (
        'Tab in a prose line makes no content change and keeps the focus',
        'Mix the dough by hand\n- Buy flour\n',
        'Mix the',
      ),
      (
        'Tab in a heading makes no content change and keeps the focus',
        '- Buy flour\n## Feeding schedule\n',
        '## Feed',
      ),
      (
        'Tab in a quote makes no content change and keeps the focus',
        '- Buy flour\n> Keep the starter warm\n',
        '> Keep',
      ),
      (
        'Tab in a code block line that looks like a list item makes no content change and keeps the focus',
        '- Buy flour\n```\n- not a list item\n```\n',
        '- not a',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi308Topic(tester);
        final caret = TextSelection.collapsed(
          offset: _wi308After(text, needle),
        );
        await _wi308Hold(tester, rig, text, caret);
        expect(_wi308Indent(text, caret), isNull, reason: 'fixture');
        expect(_wi308Indent(text, caret, outdent: true), isNull);
        final changes = _wi308Record(tester, rig);

        for (final shift in [false, true]) {
          expect(await _wi308Tab(tester, shift: shift), isTrue);
          expect(rig.fieldFocused(tester), isTrue, reason: 'shift $shift');
          expect(rig.fieldText(tester), text);
          expect(rig.fieldSelection(tester), caret);
        }
        expect(changes.fieldTexts, isEmpty);
        expect(changes.contents, isEmpty, reason: '0 content changes');
        await rig.advance(tester, _debounce);
        expect(changes.contents, isEmpty);
      }, variant: _ios);
    }

    testWidgets(
      'Tab on the first list item which has no sibling above makes no content change and keeps the focus',
      (tester) async {
        final rig = await _wi308Topic(tester);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Flat, '- Buy'),
        );
        await _wi308Hold(tester, rig, _wi308Flat, caret);
        expect(_wi308Indent(_wi308Flat, caret), isNull, reason: 'fixture');
        final changes = _wi308Record(tester, rig);

        expect(await _wi308Tab(tester), isTrue);

        expect(changes.contents, isEmpty);
        expect(rig.fieldText(tester), _wi308Flat);
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );
  });

  group('AC4 a held Tab', () {
    testWidgets(
      'a held Tab applies one more indent step per key repeat as indentLines allows and never moves the focus',
      (tester) async {
        final rig = await _wi308Topic(tester);
        final caret = TextSelection.collapsed(
          offset: _wi308After(_wi308Nested, '- Bake'),
        );
        await _wi308Hold(tester, rig, _wi308Nested, caret);
        // The oracle: indentLines applied once per key down or repeat.
        final steps = <String>[];
        var text = _wi308Nested;
        var selection = caret;
        for (var i = 0; i < 4; i++) {
          final next = _wi308Indent(text, selection);
          if (next == null) break;
          (text, selection) = next;
          steps.add(text);
        }
        expect(steps, hasLength(2), reason: 'fixture: two steps, then none');
        final changes = _wi308Record(tester, rig);

        expect(
          await tester.sendKeyDownEvent(LogicalKeyboardKey.tab),
          isTrue,
          reason: 'the key down is consumed',
        );
        await tester.pump();
        expect(rig.fieldText(tester), steps[0]);
        for (var repeat = 1; repeat <= 3; repeat++) {
          expect(
            await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab),
            isTrue,
            reason: 'repeat $repeat is consumed',
          );
          await tester.pump();
          expect(rig.fieldFocused(tester), isTrue, reason: 'repeat $repeat');
          expect(rig.fieldText(tester), isNot(contains('\t')));
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
        await tester.pump();

        expect(rig.fieldText(tester), steps.last);
        expect(rig.fieldSelection(tester), selection);
        expect(changes.fieldTexts, steps, reason: 'one change per step');
        expect(changes.contents, [for (final s in steps) _wi308TopicSaved(s)]);
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'a held Shift-Tab outdents one step per key repeat and never moves the focus',
      (tester) async {
        final rig = await _wi308Topic(tester);
        const text = '- Buy flour\n  - Proof the dough\n    - Bake at noon\n';
        final caret = TextSelection.collapsed(
          offset: _wi308After(text, '- Bake'),
        );
        await _wi308Hold(tester, rig, text, caret);
        final steps = <String>[];
        var now = text;
        var selection = caret;
        for (var i = 0; i < 4; i++) {
          final next = _wi308Indent(now, selection, outdent: true);
          if (next == null) break;
          (now, selection) = next;
          steps.add(now);
        }
        expect(steps, hasLength(2), reason: 'fixture: two steps, then none');
        final changes = _wi308Record(tester, rig);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.tab), isTrue);
        for (var repeat = 1; repeat <= 2; repeat++) {
          expect(
            await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab),
            isTrue,
          );
          await tester.pump();
          expect(rig.fieldFocused(tester), isTrue, reason: 'repeat $repeat');
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();

        expect(changes.fieldTexts, steps);
        expect(rig.fieldText(tester), steps.last);
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );
  });

  group('AC5 Return Backspace and the arrows pass through', () {
    testWidgets(
      'after a Tab indent a hardware Return still continues the list and Backspace and the arrows behave as before',
      (tester) async {
        final rig = await pumpEditorApp(tester, size: MobileSize.iPad);
        const text = '- Buy flour\n- Proof the dough';
        await _wi308Hold(
          tester,
          rig,
          text,
          const TextSelection.collapsed(offset: text.length),
        );
        expect(await _wi308Tab(tester), isTrue);
        const indented = '- Buy flour\n  - Proof the dough';
        expect(rig.fieldText(tester), indented, reason: 'Tab indented it');
        expect(
          rig.fieldSelection(tester),
          const TextSelection.collapsed(offset: indented.length),
        );

        // Return: the key event goes back to iOS, which sends it as text
        // input (Spec #296 TD2); the field's Return formatter continues
        // the list (#297).
        expect(
          await tester.sendKeyEvent(LogicalKeyboardKey.enter),
          isFalse,
          reason: 'the key layer does not take Return',
        );
        await tester.pump();
        expect(
          rig.fieldText(tester),
          indented,
          reason: 'the key edits nothing',
        );
        await tester.showKeyboard(_wi308Editable(rig));
        const returned = '$indented\n';
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: returned,
            selection: TextSelection.collapsed(offset: returned.length),
          ),
        );
        await tester.pump();
        final continued = returnEdit(
          oldText: indented,
          oldSelection: const SegmentSelection.collapsed(indented.length),
          newText: returned,
          newSelection: const SegmentSelection.collapsed(returned.length),
          composing: false,
        );
        expect(continued, isNotNull, reason: 'fixture: Return continues');
        expect(rig.fieldText(tester), continued!.text);
        expect(continued.text, '$indented\n  - ', reason: 'nested item');

        // Backspace goes back to iOS too.
        expect(
          await tester.sendKeyEvent(LogicalKeyboardKey.backspace),
          isFalse,
          reason: 'the key layer does not take Backspace',
        );
        await tester.pump();
        expect(rig.fieldText(tester), continued.text);

        // The arrows are the field's own: from the new item's text start
        // they step over its hidden marker (#305, Spec #299) to the end of
        // the line above and back.
        final end = continued.text.length;
        expect(
          rig.fieldSelection(tester),
          TextSelection.collapsed(offset: end),
        );
        expect(await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft), isTrue);
        await tester.pump();
        expect(
          rig.fieldSelection(tester),
          const TextSelection.collapsed(offset: indented.length),
        );
        expect(
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight),
          isTrue,
        );
        await tester.pump();
        expect(
          rig.fieldSelection(tester),
          TextSelection.collapsed(offset: end),
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        // The extent one left lands in the hidden marker, which the live
        // preview clamps out of to the line start (#305 clampMarkerSelection).
        expect(
          rig.fieldSelection(tester),
          TextSelection(baseOffset: end, extentOffset: indented.length + 1),
          reason: 'Shift-arrow selects natively',
        );
        expect(await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp), isTrue);
        await tester.pump();
        expect(
          rig.fieldSelection(tester).extentOffset,
          lessThan(indented.length + 1),
          reason: 'arrow up moves to the line above',
        );
        expect(rig.fieldFocused(tester), isTrue);
      },
      variant: _ios,
    );
  });
}
