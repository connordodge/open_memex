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
import 'package:open_memex_app/src/db.dart' show NoteTitle;
import 'package:open_memex_app/src/mobile/editor/live_preview_model.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/mobile/read/read_blocks.dart'
    show ReadSpanKind;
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

  group('AC13 AC15 pinned controller contracts', () {
    testWidgets(
      'setting focus to its current value does not notify listeners',
      (tester) async {
        final controller = LivePreviewController(text: 'A **one** b\n');
        addTearDown(controller.dispose);
        var notified = 0;
        controller.addListener(() => notified++);

        controller.focused = false;
        expect(notified, 0, reason: 'already unfocused');
        controller.focused = true;
        expect(notified, 1);
        controller.focused = true;
        expect(notified, 1, reason: 'already focused');
        controller.focused = false;
        expect(notified, 2);
      },
      variant: _ios,
    );

    testWidgets(
      'thawReveal without a freeze notifies nobody and a second freezeReveal keeps the first frozen selection',
      (tester) async {
        const text = 'A **one** b **two** c\n';
        final controller = LivePreviewController(text: text)
          ..focused = true
          ..selection = const TextSelection.collapsed(offset: 4);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        var notified = 0;
        controller.addListener(() => notified++);

        controller.thawReveal();
        expect(notified, 0, reason: 'nothing was frozen');

        controller.freezeReveal();
        controller.selection = const TextSelection.collapsed(offset: 14);
        controller.freezeReveal();
        final span = _build(context, controller);
        // "**one**" stays revealed, "**two**" stays hidden.
        expect(_sizeAt(span, 2), isNot(0), reason: 'the first selection');
        expect(_sizeAt(span, text.indexOf('**two') + 1), 0);

        notified = 0;
        controller.thawReveal();
        expect(notified, 1, reason: 'thaw notifies once');
        controller.thawReveal();
        expect(notified, 1, reason: 'a second thaw does nothing');
        final thawed = _build(context, controller);
        expect(_sizeAt(thawed, text.indexOf('**two') + 1), isNot(0));
        expect(_sizeAt(thawed, 2), 0);
      },
      variant: _ios,
    );

    testWidgets(
      'a reveal frozen before the text got shorter is clamped to the new text and reveals the token at its end',
      (tester) async {
        const longText = 'A **one** b **two** c\n';
        const shortText = 'A **one**';
        final controller = LivePreviewController(text: longText)
          ..focused = true
          ..selection = TextSelection.collapsed(offset: longText.length);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);

        controller.freezeReveal();
        controller.value = const TextEditingValue(text: shortText);
        final span = _build(context, controller);
        expect(span.toPlainText(), shortText);
        // The frozen caret (past the new end) stands at the new end, which
        // touches "**one**": it shows.
        expect(_sizeAt(span, 2), isNot(0), reason: 'the opening **');
        expect(_sizeAt(span, shortText.length - 1), isNot(0), reason: 'the **');

        controller.thawReveal();
        final thawed = _build(context, controller);
        expect(_sizeAt(thawed, 2), 0, reason: 'no selection once thawed');
      },
      variant: _ios,
    );

    testWidgets(
      'the note titles decide wikilink resolution without notifying and unloaded titles resolve every link',
      (tester) async {
        const text = '[[Garden plan]] and [[Other note]]\n';
        final controller = LivePreviewController(text: text);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        var notified = 0;
        controller.addListener(() => notified++);
        final resolved = MobileMarkdownStyles.span(
          ReadSpanKind.wikilink,
          resolved: true,
        )!;
        final unresolved = MobileMarkdownStyles.span(
          ReadSpanKind.wikilink,
          resolved: false,
        )!;
        final garden = text.indexOf('Garden');
        final other = text.indexOf('Other');
        Color? colorAt(int i) =>
            styleAt(styledRuns(_build(context, controller)), i).color;

        controller.noteTitles = null;
        expect(colorAt(garden), resolved.color, reason: 'unloaded');
        expect(colorAt(other), resolved.color, reason: 'unloaded');

        controller.noteTitles = [
          NoteTitle(id: 'a', title: 'Garden plan', updatedAt: 1),
        ];
        expect(colorAt(garden), resolved.color);
        expect(colorAt(other), unresolved.color);
        expect(colorAt(garden), isNot(unresolved.color));

        controller.noteTitles = [
          NoteTitle(id: 'b', title: 'Other note', updatedAt: 2),
        ];
        expect(colorAt(garden), unresolved.color, reason: 'a new list');
        expect(colorAt(other), resolved.color, reason: 'a new list');

        controller.noteTitles = null;
        expect(colorAt(other), resolved.color, reason: 'unloaded again');
        expect(notified, 0, reason: 'setting titles never notifies');
      },
      variant: _ios,
    );

    testWidgets(
      'the caret height is the body caret on a body line and follows the heading size and the text scale',
      (tester) async {
        const text = '# Big title\n### Third\nbody words\n';
        final controller = LivePreviewController(text: text);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        final styles = MobileMarkdownStyles.of(context);
        final body = mobileBodyStyle();
        double at(int base, [int? extent]) {
          controller.selection = TextSelection(
            baseOffset: base,
            extentOffset: extent ?? base,
          );
          return controller.caretHeight(context, body);
        }

        final h1 = at(text.indexOf('title'));
        final h3 = at(text.indexOf('Third'));
        final plain = at(text.indexOf('words'));
        expect(plain, closeTo(21, 0.01), reason: 'the 21 pt body caret');
        expect(h1, closeTo(styles.heading(1).fontSize! * 21 / 17, 0.01));
        expect(h3, closeTo(styles.heading(3).fontSize! * 21 / 17, 0.01));
        expect(h1, greaterThan(h3));
        expect(h3, greaterThan(plain));

        // The extent's line decides, not the base's.
        expect(at(text.indexOf('words'), 2), closeTo(h1, 0.01));
        expect(at(2, text.indexOf('words')), closeTo(plain, 0.01));
        // A line starts at its first code unit: the heading's end of line
        // is the heading's, the next line's start is the next line's.
        expect(at(text.indexOf('\n')), closeTo(h1, 0.01));
        expect(at(text.indexOf('\n') + 1), closeTo(h3, 0.01));
        expect(at(text.length), closeTo(plain, 0.01), reason: 'empty last');
        // No selection: the body caret.
        controller.selection = const TextSelection.collapsed(offset: -1);
        expect(controller.caretHeight(context, body), closeTo(21, 0.01));
        // A style without a size falls back to 14.
        controller.selection = TextSelection.collapsed(
          offset: text.indexOf('words'),
        );
        expect(
          controller.caretHeight(context, const TextStyle()),
          closeTo(14 * 21 / 17, 0.01),
        );
        // Empty text has no lines: the body caret.
        controller.value = const TextEditingValue(
          selection: TextSelection.collapsed(offset: 0),
        );
        expect(controller.caretHeight(context, body), closeTo(21, 0.01));

        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        controller.value = const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: 30),
        );
        final scaledContext = tester.element(find.byType(TextField));
        expect(
          controller.caretHeight(scaledContext, body),
          closeTo(42, 0.01),
          reason: 'the body caret at 200 percent',
        );
        controller.selection = const TextSelection.collapsed(offset: 4);
        expect(
          controller.caretHeight(scaledContext, body),
          closeTo(styles.heading(1).fontSize! * 2 * 21 / 17, 0.01),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the composing underline joins a strike through and only draws while composing and valid',
      (tester) async {
        const text = '~~gone~~ then more\n';
        final controller = LivePreviewController(text: text);
        addTearDown(controller.dispose);
        final context = await _host(tester, controller);
        controller.value = const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 2, end: 6),
        );

        final on = styleAt(
          styledRuns(_build(context, controller, withComposing: true)),
          3,
        );
        expect(on.decoration?.contains(TextDecoration.underline), isTrue);
        expect(on.decoration?.contains(TextDecoration.lineThrough), isTrue);
        final plainWord = styleAt(
          styledRuns(_build(context, controller, withComposing: true)),
          text.indexOf('then'),
        );
        expect(
          plainWord.decoration?.contains(TextDecoration.underline) ?? false,
          isFalse,
        );

        final off = styleAt(styledRuns(_build(context, controller)), 3);
        expect(
          off.decoration?.contains(TextDecoration.underline) ?? false,
          isFalse,
        );
        expect(off.decoration?.contains(TextDecoration.lineThrough), isTrue);

        controller.value = const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: 4),
        );
        final none = styleAt(
          styledRuns(_build(context, controller, withComposing: true)),
          3,
        );
        expect(
          none.decoration?.contains(TextDecoration.underline) ?? false,
          isFalse,
        );
      },
      variant: _ios,
    );
  });
}
