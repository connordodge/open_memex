// WI #304 (Spec #299 Reqs 1, 2, 9, 10, 20, 21; rulings D7, D17): the
// LivePreviewController contracts that need no layout. The span it builds
// holds only TextSpans and keeps the text code unit for code unit (the caret
// and selection map to the right code units); focus and thaw notify with the
// value unchanged; the per-line cache is refreshed from the current value
// inside buildTextSpan, so a typed character re-parses one line, in the
// controller and through the editor. The old tint controller is gone.
//
// Invented note text only.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_controller.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_model.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_chrome.dart';

import '../../support/editor_scope.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/long_note_fixtures.dart';
import '../../support/mobile_live_preview_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A valid Attachment hash (64 lowercase hex characters starting `ab`).
final String _hash = 'ab${'c' * 62}';

String _obj(String name) => 'objects/ab/$_hash/$name';

/// A note holding every construct of Spec Req 4 and Req 5, list items and
/// quotes included, LF line ends.
final String _everyConstruct = [
  '# Heading one with **bold**',
  '###### Heading six',
  'Plain words, **bold**, __strong__, _it_, *it*, ***both***, ~~gone~~ '
      'and `code`.',
  'A [link](https://example.com/a), [report.pdf](${_obj('report.pdf')}), '
      '[[Garden plan]], [[Garden plan|the plan]] and [[Ada Park~person|Ada]].',
  'See ![[2026-11-30#^abc12]] inline, #work and https://example.org/x today.',
  '- item with **bold**',
  '  - nested [[Garden plan]]',
  '1. first `code`',
  '- [ ] task for [[Task Note]]',
  '- [x] done _it_',
  '> quote with ~~gone~~',
  '---',
  '![photo.png](${_obj('photo.png')})',
  '[notes.txt](${_obj('notes.txt')})',
  '![[2026-11-29#^q1w2e3]]',
  '```',
  '**not bold** [[Not Link]]',
  '```',
  '| Name | Qty |',
  '| --- | --- |',
  '| Pear | 3 |',
  '**[[Nested]]** end',
  '',
].join('\n');

/// Pumps a plain host field over [controller] and returns its context.
Future<BuildContext> _host(
  WidgetTester tester,
  LivePreviewController controller,
) async {
  await tester.pumpWidget(
    editorScope(
      MaterialApp(
        home: Material(
          child: TextField(
            controller: controller,
            maxLines: null,
            style: mobileBodyStyle(),
          ),
        ),
      ),
    ),
  );
  return tester.element(find.byType(TextField));
}

TextSpan _build(
  BuildContext context,
  LivePreviewController controller, {
  bool withComposing = false,
}) => controller.buildTextSpan(
  context: context,
  style: mobileBodyStyle(),
  withComposing: withComposing,
);

/// Whether [span] and every span under it is a TextSpan.
bool _onlyTextSpans(InlineSpan span) {
  var only = true;
  span.visitChildren((s) {
    if (s is! TextSpan) only = false;
    return true;
  });
  return only;
}

/// The effective font size of the code unit at [offset] of [span].
double? _sizeAt(InlineSpan span, int offset) =>
    styleAt(styledRuns(span, mobileBodyStyle()), offset).fontSize;

/// Asserts [span] holds only TextSpans and spells [text] exactly.
void _expectExact(InlineSpan span, String text, String when) {
  expect(_onlyTextSpans(span), isTrue, reason: 'only TextSpans $when');
  final plain = span.toPlainText();
  expect(plain.length, text.length, reason: 'length $when');
  expect(plain == text, isTrue, reason: 'code unit for code unit $when');
}

void main() {
  holdFontFetches();

  group('AC1 the old tint is gone', () {
    test('the old tint controller and tint function are gone from the mobile editor', () {
      final source = File('lib/src/mobile/editor/mobile_editor.dart')
          .readAsStringSync();
      expect(source, isNot(contains('_MarkdownTintController')));
      expect(source, isNot(contains('_tint(')));
      expect(source, contains('LivePreviewController'));
    });
  });

  group('AC1 the drawn span keeps the text', () {
    testWidgets(
      'the span holds only TextSpans and keeps the text for every construct and every caret with LF and CRLF line ends',
      (tester) async {
        for (final (ends, text) in [
          ('LF', _everyConstruct),
          ('CRLF', _everyConstruct.replaceAll('\n', '\r\n')),
        ]) {
          final controller = LivePreviewController(text: text);
          addTearDown(controller.dispose);
          final context = await _host(tester, controller);
          final heading = MobileMarkdownStyles.of(context).heading(1);

          controller.focused = false;
          var span = _build(context, controller);
          _expectExact(span, text, '$ends without focus');
          expect(
            _sizeAt(span, text.indexOf('Heading one')),
            heading.fontSize,
            reason: 'the note is rendered ($ends)',
          );

          controller.focused = true;
          for (var caret = 0; caret <= text.length; caret++) {
            controller.selection = TextSelection.collapsed(offset: caret);
            span = _build(context, controller);
            _expectExact(span, text, '$ends caret $caret');
          }
          for (final (base, extent) in [
            (0, text.length),
            (5, 60),
            (text.length, 3),
          ]) {
            controller.selection = TextSelection(
              baseOffset: base,
              extentOffset: extent,
            );
            _expectExact(
              _build(context, controller),
              text,
              '$ends range $base-$extent',
            );
          }
          controller.value = TextEditingValue(
            text: text,
            selection: const TextSelection.collapsed(offset: 10),
            composing: const TextRange(start: 8, end: 14),
          );
          _expectExact(
            _build(context, controller, withComposing: true),
            text,
            '$ends composing',
          );
        }
      },
      variant: _ios,
    );

    for (final (name, kind) in [
      (
        'the span keeps the prose long note fixture code unit for code unit',
        LongNoteKind.n1Plain120k,
      ),
      (
        'the span keeps the bullets long note fixture code unit for code unit',
        LongNoteKind.n2Bullets120k,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final note = longNote(kind);
        final controller = LivePreviewController(text: note.text);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        final h2 = MobileMarkdownStyles.of(context).heading(2);
        final heading = note.text.indexOf('## ');
        expect(heading, isNonNegative, reason: 'the fixture has headings');

        for (final focused in [false, true]) {
          controller.focused = focused;
          controller.selection = TextSelection.collapsed(
            offset: note.text.length ~/ 2,
          );
          final span = _build(context, controller);
          _expectExact(span, note.text, 'focused $focused');
          expect(
            _sizeAt(span, heading + 3),
            h2.fontSize,
            reason: 'a ## line is drawn as a heading (focused $focused)',
          );
        }
      }, variant: _ios);
    }
  });

  group('AC15 focus and reveal notify with the value unchanged', () {
    testWidgets(
      'a focus change notifies listeners and leaves the value unchanged',
      (tester) async {
        const text = 'A **one** b\n';
        final controller = LivePreviewController(text: text);
        addTearDown(controller.dispose);
        controller.selection = const TextSelection.collapsed(offset: 4);
        final before = controller.value;
        var notified = 0;
        controller.addListener(() => notified++);

        controller.focused = true;
        expect(controller.focused, isTrue);
        expect(notified, greaterThan(0), reason: 'focus gained notifies');
        expect(controller.value, before);

        notified = 0;
        controller.focused = false;
        expect(controller.focused, isFalse);
        expect(notified, greaterThan(0), reason: 'focus lost notifies');
        expect(controller.value, before);
      },
      variant: _ios,
    );
  });

  group('AC13 freeze and thaw keep the value', () {
    testWidgets(
      'freezeReveal and thawReveal leave the value unchanged and thawReveal notifies listeners',
      (tester) async {
        const text = 'A **one** b **two** c\n';
        final controller = LivePreviewController(text: text)
          ..focused = true
          ..selection = const TextSelection.collapsed(offset: 4);
        addTearDown(controller.dispose);
        var notified = 0;
        controller.addListener(() => notified++);

        final before = controller.value;
        controller.freezeReveal();
        expect(controller.value, before, reason: 'freeze');
        controller.selection = const TextSelection.collapsed(offset: 14);
        final moved = controller.value;
        notified = 0;
        controller.thawReveal();
        expect(controller.value, moved, reason: 'thaw');
        expect(controller.text, text);
        expect(notified, greaterThan(0), reason: 'thaw redraws the field');
      },
      variant: _ios,
    );
  });

  group('AC19 parse work', () {
    testWidgets(
      'building the span again for unchanged text parses no line and one typed character parses one',
      (tester) async {
        final note = longNote(LongNoteKind.n1Plain120k);
        final controller = LivePreviewController(text: note.text);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        _build(context, controller);

        var before = LivePreviewModel.debugLinesParsed;
        _build(context, controller);
        controller.selection = const TextSelection.collapsed(offset: 40);
        _build(context, controller);
        expect(LivePreviewModel.debugLinesParsed - before, 0);

        final at = note.lines[0].length + 1 + 3;
        before = LivePreviewModel.debugLinesParsed;
        controller.text = note.text.replaceRange(at, at, 'x');
        _build(context, controller);
        expect(LivePreviewModel.debugLinesParsed - before, 1);
      },
      variant: _ios,
    );

    for (final (name, kind) in [
      (
        'one character typed into the prose long note in the editor parses exactly one line',
        LongNoteKind.n1Plain120k,
      ),
      (
        'one character typed into the bullets long note in the editor parses exactly one line',
        LongNoteKind.n2Bullets120k,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final note = longNote(kind);
        final person = '${note.text}\n';
        final rig = await pumpLivePreview(tester, person: person);
        rig.controller(tester);
        // A line that is not a heading, a fence or a table line.
        final line = note.lines.indexWhere(
          (l) => l.length > 10 && !l.startsWith('#'),
          5,
        );
        var at = 0;
        for (var i = 0; i < line; i++) {
          at += note.lines[i].length + 1;
        }
        at += 4;
        final typed = person.replaceRange(at, at, 'x');

        final before = LivePreviewModel.debugLinesParsed;
        await rig.editor.type(tester, typed);
        expect(rig.text(tester), typed);
        expect(LivePreviewModel.debugLinesParsed - before, 1);
        expect(rig.contentChanges, hasLength(1));
        expect(rig.drawnSpan(tester).toPlainText() == typed, isTrue);
      }, variant: _ios);
    }
  });
}
