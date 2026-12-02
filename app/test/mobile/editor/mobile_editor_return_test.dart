// WI #297 (Spec #296 Req 1-7, Technical Decision 2): Return in the mobile
// editor field continues lists through a TextInputFormatter that calls
// `returnEdit`. Return is delivered as iOS sends it, soft keyboard or iPad
// hardware keyboard alike: a platform text update
// (`tester.testTextInput.updateEditingValue`, which runs the field's
// input formatters). Programmatic `controller.value` writes don't run
// formatters, so they are never continued.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileBodyWithPerson;
import 'package:open_memex_app/src/state/editor_controller.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// Today's stored body with person section [person] (its Topics footer kept).
String _wi297TodaySaved(String person) =>
    mobileBodyWithPerson(wi261TodayBody, person, isDaily: true);

Finder _wi297Editable(EditorRig rig) => find.descendant(
  of: rig.field,
  matching: find.byType(EditableText),
  matchRoot: true,
);

TextEditingController _wi297Controller(WidgetTester tester, EditorRig rig) =>
    tester.widget<EditableText>(_wi297Editable(rig)).controller;

/// Opens the platform text input on the field (the keyboard is up).
Future<void> _wi297Attach(WidgetTester tester, EditorRig rig) async {
  await rig.keyboardUp(tester);
  await tester.showKeyboard(_wi297Editable(rig));
  await tester.pump();
}

/// Sends [text] with the caret at [caret] as a platform text update (the
/// soft keyboard, or an iPad hardware keyboard), with [composing] marked.
Future<void> _wi297Send(
  WidgetTester tester,
  String text,
  int caret, {
  TextRange composing = TextRange.empty,
}) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
      composing: composing,
    ),
  );
  await tester.pump();
}

/// Sends a platform Return at the caret of the field's current text.
Future<void> _wi297Return(WidgetTester tester, EditorRig rig) async {
  final value = _wi297Controller(tester, rig).value;
  final at = value.selection.start;
  await _wi297Send(
    tester,
    value.text.replaceRange(at, value.selection.end, '\n'),
    at + 1,
  );
}

void _wi297ExpectField(
  WidgetTester tester,
  EditorRig rig,
  String text,
  int caret,
) {
  expect(rig.fieldText(tester), text);
  expect(rig.fieldSelection(tester), TextSelection.collapsed(offset: caret));
}

void main() {
  holdFontFetches();

  testWidgets(
    'a platform Return at the end of a task continues it in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TopicPerson;
      // The caret at the end of `- [ ] Try the overnight levain`.
      final end = person.length - 1;
      await _wi297Send(tester, person, end);
      expect(rig.fieldSelection(tester), TextSelection.collapsed(offset: end));

      await _wi297Return(tester, rig);

      final continued = '${person.substring(0, end)}\n- [ ] \n';
      _wi297ExpectField(tester, rig, continued, end + '\n- [ ] '.length);
      await rig.advance(tester, _debounce);
      expect(rig.savedBodies(wi261TopicNote), ['$continued$wi261TopicFooter']);
    },
    variant: _ios,
  );

  testWidgets(
    'a platform Return on an empty task item ends the list in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      const typed = '$person- [ ] ';
      await _wi297Send(tester, typed, typed.length);
      _wi297ExpectField(tester, rig, typed, typed.length);

      await _wi297Return(tester, rig);

      // The marker goes in place; no new line is added.
      _wi297ExpectField(tester, rig, person, person.length);
    },
    variant: _ios,
  );

  testWidgets(
    'a programmatic write that ends in a line break after a list item is not continued',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      // Control: the same field continues a platform Return.
      const eggs = '$person- [ ] Eggs';
      await _wi297Send(tester, eggs, eggs.length);
      await _wi297Return(tester, rig);
      const continued = '$eggs\n- [ ] ';
      _wi297ExpectField(tester, rig, continued, continued.length);

      // A whole value written to the field's controller (load, refill,
      // the accessory bar, add photo).
      final controller = _wi297Controller(tester, rig);
      const written = '$person- [ ] Milk\n';
      controller.value = const TextEditingValue(
        text: written,
        selection: TextSelection.collapsed(offset: written.length),
      );
      await tester.pump();
      _wi297ExpectField(tester, rig, written, written.length);

      // Text alone.
      const bullet = '$person- Bread\n';
      controller.text = bullet;
      await tester.pump();
      expect(rig.fieldText(tester), bullet);

      await rig.advance(tester, _debounce);
      expect(rig.savedBodies(wi261TodayNote), [_wi297TodaySaved(bullet)]);
    },
    variant: _ios,
  );

  testWidgets(
    'one continued Return reaches the editor controller as one content change',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const eggs = '$wi261TodayPerson- [ ] Eggs';
      await _wi297Send(tester, eggs, eggs.length);

      final contents = <String>[];
      final sub = rig.container.listen(
        editorControllerProvider.select((s) => s.contentMd),
        (_, next) => contents.add(next),
      );
      addTearDown(sub.close);
      final controller = _wi297Controller(tester, rig);
      final fieldTexts = <String>[];
      var last = controller.text;
      void onField() {
        if (controller.text == last) return;
        last = controller.text;
        fieldTexts.add(last);
      }

      controller.addListener(onField);
      addTearDown(() => controller.removeListener(onField));

      await _wi297Return(tester, rig);
      await tester.pump();
      await tester.pump();

      const continued = '$eggs\n- [ ] ';
      expect(fieldTexts, [continued], reason: 'one field value change');
      expect(contents, [_wi297TodaySaved(continued)], reason: 'one change');
      await rig.advance(tester, _debounce);
      expect(rig.savedBodies(wi261TodayNote), [_wi297TodaySaved(continued)]);
      expect(contents, [_wi297TodaySaved(continued)]);
    },
    variant: _ios,
  );

  testWidgets(
    'a platform Return continues a list in a Daily note person section',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      // The caret at the end of `- [ ] Return library books #errands`.
      final end = person.length - 1;
      await _wi297Send(tester, person, end);

      await _wi297Return(tester, rig);

      final continued = '${person.substring(0, end)}\n- [ ] \n';
      _wi297ExpectField(tester, rig, continued, end + '\n- [ ] '.length);
      await rig.advance(tester, _debounce);
      expect(rig.savedBodies(wi261TodayNote), [_wi297TodaySaved(continued)]);
    },
    variant: _ios,
  );

  testWidgets(
    'an autocorrect update that also writes the line break continues the list in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      const typo = '$person- teh';
      await _wi297Send(tester, typo, typo.length);

      const corrected = '$person- the\n';
      await _wi297Send(tester, corrected, corrected.length);

      const continued = '$person- the\n- ';
      _wi297ExpectField(tester, rig, continued, continued.length);
    },
    variant: _ios,
  );

  testWidgets(
    'a platform Return with an active composing range is left as sent in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      const eggs = '$person- [ ] Eggs';
      await _wi297Send(tester, eggs, eggs.length);

      const marked = '$eggs\n';
      await _wi297Send(
        tester,
        marked,
        marked.length,
        composing: TextRange(start: eggs.length - 4, end: eggs.length),
      );
      expect(rig.fieldText(tester), marked, reason: 'left as sent');

      // Control: the next Return without a composing range continues.
      const milk = '$marked- [ ] Milk';
      await _wi297Send(tester, milk, milk.length);
      await _wi297Return(tester, rig);
      const continued = '$milk\n- [ ] ';
      _wi297ExpectField(tester, rig, continued, continued.length);
    },
    variant: _ios,
  );
  testWidgets(
    'a platform update that writes a whole line after a task is left as sent in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TopicPerson;
      await _wi297Send(tester, person, person.length);

      // One update writes the whole line `- [ ] Bake on Sunday` and its
      // line break at the start of the empty line below the task (a paste,
      // a dictation, or the test rig typing).
      const pasted = '$person- [ ] Bake on Sunday\n';
      await _wi297Send(tester, pasted, pasted.length);

      _wi297ExpectField(tester, rig, pasted, pasted.length);
      await rig.advance(tester, _debounce);
      expect(rig.savedBodies(wi261TopicNote), ['$pasted$wi261TopicFooter']);
    },
    variant: _ios,
  );

  testWidgets(
    'a platform Return right after a composing range was committed is left as sent in the mobile editor',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      await _wi297Attach(tester, rig);
      const person = wi261TodayPerson;
      const eggs = '$person- [ ] Eggs';
      // The field holds marked text (the old value carries the range).
      await _wi297Send(
        tester,
        eggs,
        eggs.length,
        composing: TextRange(start: eggs.length - 4, end: eggs.length),
      );
      expect(rig.fieldText(tester), eggs);

      // The update commits the marked text and writes the line break.
      const committed = '$eggs\n';
      await _wi297Send(tester, committed, committed.length);
      expect(rig.fieldText(tester), committed, reason: 'left as sent');
      expect(
        rig.fieldSelection(tester),
        TextSelection.collapsed(offset: committed.length),
      );
    },
    variant: _ios,
  );

  testWidgets(
    'the field return formatter is its first input formatter and leaves a Return alone while either value is composing',
    (tester) async {
      final rig = await pumpEditorApp(tester);
      final formatters = tester.widget<TextField>(rig.field).inputFormatters;
      expect(formatters, isNotNull);
      expect(formatters, isNotEmpty);
      final formatter = formatters![0];

      const before = '- a';
      const sent = '- a\n';
      const live = TextRange(start: 2, end: 3);
      const collapsedAt = TextRange.collapsed(3);

      TextEditingValue value(String text, int caret, TextRange composing) =>
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: caret),
            composing: composing,
          );

      TextEditingValue run(TextRange oldRange, TextRange newRange) =>
          formatter.formatEditUpdate(
            value(before, before.length, oldRange),
            value(sent, sent.length, newRange),
          );

      // Neither value composing, an invalid range or a collapsed one: the
      // Return continues the item.
      for (final (oldRange, newRange) in [
        (TextRange.empty, TextRange.empty),
        (collapsedAt, TextRange.empty),
        (TextRange.empty, TextRange.collapsed(4)),
        (collapsedAt, TextRange.collapsed(4)),
      ]) {
        final out = run(oldRange, newRange);
        expect(out.text, '- a\n- ', reason: '$oldRange / $newRange');
        expect(out.selection, const TextSelection.collapsed(offset: 6));
      }

      // Either value carrying a live range: left as sent.
      for (final (oldRange, newRange) in [
        (live, TextRange.empty),
        (TextRange.empty, const TextRange(start: 2, end: 4)),
        (live, const TextRange(start: 2, end: 4)),
      ]) {
        final out = run(oldRange, newRange);
        expect(out.text, sent, reason: '$oldRange / $newRange');
        expect(out.selection, const TextSelection.collapsed(offset: 4));
      }
    },
    variant: _ios,
  );
}
