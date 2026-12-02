// WI #305 (Spec #299 Reqs 6, 11; rulings D6, D8, D11, D17): list and quote
// lines in the live-preview editor. Markers are hidden and take the room of
// the glyph the decoration layer draws over them (a bullet, a number as
// written, #301's checkbox, the quote bar); the caret clamp (D8) keeps the
// caret out of markers on every write; a Backspace at an item's text start
// removes the whole marker through `inputFormatters[1]` (D6).
//
// Every test pumps the real editor on Today through the live-preview rig
// (D11). Geometry is read from the pumped field's own boxes and compared
// with closeTo; expected read-view positions come from #301's shared
// metrics, the ones the read view lays its rows out with.
//
// Invented note text only.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/list_markers.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/wi305_list_decorations.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The marker of [person]'s item line starting at [lineStart].
ListMarker _markerAt(String person, int lineStart) =>
    listMarkers(person).firstWhere((m) => m.start == lineStart);

/// The marker of [person]'s first item line holding [needle].
ListMarker _markerOf(String person, String needle) {
  final at = wi305At(person, needle);
  return listMarkers(
    person,
  ).lastWhere((m) => m.start <= at, orElse: () => fail('no item at $needle'));
}

void main() {
  holdFontFetches();

  group('AC1 bullet glyph and text start', () {
    const person =
        'Lead\n'
        '- Depth zero\n'
        '  - Depth one\n'
        '    - Depth two\n'
        '      - Depth three\n'
        '        - Depth four\n'
        '\t- Tab nested\n'
        'Tail\n';

    for (final (name, size, scale) in [
      (
        'a bullet item draws a bullet in fg2 and starts its text where the read view does at every nesting level on iPhone',
        MobileSize.iPhone,
        null,
      ),
      (
        'a bullet item draws a bullet in fg2 and starts its text where the read view does at every nesting level on iPad',
        MobileSize.iPad,
        null,
      ),
      (
        'a bullet item draws a bullet in fg2 and starts its text where the read view does at every nesting level at 200 percent text',
        MobileSize.iPhone,
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final markers = listMarkers(person);
        expect(
          [for (final m in markers) m.indent],
          [0, 2, 4, 6, 8, 4],
          reason: 'every item line is a bullet at its level',
        );
        final rig = await pumpLivePreview(
          tester,
          person: person,
          size: size,
          textScale: scale,
        );
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);
        final styles = rig.styles(tester);
        final scaler = MediaQuery.textScalerOf(tester.element(rig.editable));
        final box = math.max(
          MobileMarkdownStyles.markerBoxWidth,
          wi305TextWidth(
            MobileMarkdownStyles.bulletGlyph,
            styles.marker,
            scaler,
          ),
        );
        final bullets = wi305Glyphs(MobileMarkdownStyles.bulletGlyph);
        expect(bullets, findsWidgets, reason: 'bullets are drawn');

        for (final m in markers) {
          final text = wi305GlyphRect(tester, rig, m.textStart);
          expect(
            text.left - left,
            closeTo(
              wi305ReadMarkerTextLeft(
                tester,
                rig,
                MobileMarkdownStyles.bulletGlyph,
                m.indent,
              ),
              wi305Eps,
            ),
            reason: 'text start of the item at indent ${m.indent}',
          );
          final glyph = wi305ElementOnLine(tester, bullets, text, 'bullet');
          expect(
            wi305RectOf(tester, glyph).center.dx - left,
            closeTo(
              MobileMarkdownStyles.listInset(m.indent) + box / 2,
              wi305Eps,
            ),
            reason: 'the bullet sits centred in its box at its level',
          );
          expect(
            wi305GlyphColor(tester, glyph),
            OmColors.fg2,
            reason: 'the bullet is fg2',
          );
        }
      }, variant: _ios);
    }
  });

  group('AC2 numbers checkboxes task text and quote bars', () {
    testWidgets(
      'numbered items draw their number as written in fg2 and start their text where the read view does',
      (tester) async {
        const person =
            'Lead\n'
            '1. First\n'
            '03. Third\n'
            '  12. Nested\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);

        for (final (needle, marker) in [
          ('First', '1.'),
          ('Third', '03.'),
          ('Nested', '12.'),
        ]) {
          final m = _markerOf(person, needle);
          final text = wi305GlyphRect(tester, rig, m.textStart);
          final glyph = wi305ElementOnLine(
            tester,
            wi305Glyphs(marker),
            text,
            'number $marker',
          );
          expect(wi305GlyphColor(tester, glyph), OmColors.fg2);
          expect(
            text.left - left,
            closeTo(
              wi305ReadMarkerTextLeft(tester, rig, marker, m.indent),
              wi305Eps,
            ),
            reason: 'text start of $needle',
          );
        }
        expect(
          wi305Glyphs('03.'),
          findsOneWidget,
          reason: 'the number keeps its leading zero',
        );
        expect(
          wi305Glyphs('3.'),
          findsNothing,
          reason: 'the number is drawn as written',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a task draws the read view checkbox and a checked task text is fg2 with no strikethrough',
      (tester) async {
        const person =
            'Lead\n'
            '- [ ] Open task\n'
            '- [x] Done task\n'
            '  - [X] Nested done\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);

        for (final (needle, done) in [
          ('Open task', false),
          ('Done task', true),
          ('Nested done', true),
        ]) {
          final m = _markerOf(person, needle);
          final text = wi305GlyphRect(tester, rig, m.textStart);
          final box = wi305ElementOnLine(
            tester,
            wi305Checkboxes(),
            text,
            'checkbox',
          );
          expect(
            (box.widget as MarkdownCheckbox).done,
            done,
            reason: '$needle checkbox state',
          );
          expect(
            wi305RectOf(tester, box).center.dx - left,
            closeTo(MobileMarkdownStyles.listInset(m.indent) + 11, wi305Eps),
            reason: 'the checkbox sits at its level',
          );
          expect(
            text.left - left,
            closeTo(wi305ReadTaskTextLeft(m.indent), wi305Eps),
            reason: 'text start of $needle',
          );
          for (var i = m.textStart; i < m.textStart + needle.length; i++) {
            final style = rig.drawnStyleAt(tester, i);
            expect(
              style.color,
              done ? OmColors.fg2 : OmColors.fg0,
              reason: '$needle text colour at $i',
            );
            expect(
              style.decoration?.contains(TextDecoration.lineThrough) ?? false,
              isFalse,
              reason: '$needle has no strikethrough',
            );
          }
        }
        expect(wi305Checkboxes(), findsNWidgets(3));
      },
      variant: _ios,
    );

    testWidgets(
      'a quote line draws the read view quote bar and starts its text after the bar and inset',
      (tester) async {
        const person =
            'Lead\n'
            '> Quoted words\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);
        final m = _markerOf(person, 'Quoted');
        expect(m.kind, ListMarkerKind.quote);
        final text = wi305GlyphRect(tester, rig, m.textStart);

        final bar = wi305RectOf(
          tester,
          wi305ElementOnLine(tester, wi305QuoteBars(), text, 'quote bar'),
        );
        expect(bar.left - left, closeTo(0, wi305Eps), reason: 'bar left');
        expect(
          bar.top,
          lessThanOrEqualTo(text.top + wi305Eps),
          reason: 'the bar spans the line',
        );
        expect(bar.bottom, greaterThanOrEqualTo(text.bottom - wi305Eps));
        expect(
          text.left - left,
          closeTo(
            MobileMarkdownStyles.quoteBarWidth +
                MobileMarkdownStyles.quoteInset,
            wi305Eps,
          ),
          reason: 'quote text start',
        );
      },
      variant: _ios,
    );
  });

  group('AC3 markers never reveal', () {
    testWidgets(
      'with the caret or a selection on an item or quote line its marker stays hidden and its glyph stays drawn',
      (tester) async {
        const person =
            'Lead\n'
            '- Bullet words\n'
            '2. Number words\n'
            '- [ ] Task words\n'
            '> Quote words\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);
        final markers = listMarkers(person);
        expect(markers, hasLength(4));
        final starts = {
          for (final m in markers)
            m.start: wi305GlyphRect(tester, rig, m.textStart).left - left,
        };

        Finder glyphOf(ListMarker m) => switch (m.kind) {
          ListMarkerKind.bullet => wi305Glyphs(
            MobileMarkdownStyles.bulletGlyph,
          ),
          ListMarkerKind.numbered => wi305Glyphs('2.'),
          ListMarkerKind.taskUnchecked ||
          ListMarkerKind.taskChecked => wi305Checkboxes(),
          ListMarkerKind.quote => wi305QuoteBars(),
        };

        for (final m in markers) {
          final lineEnd = person.indexOf('\n', m.start);
          for (final (selection, where) in [
            (TextSelection.collapsed(offset: m.textStart), 'at text start'),
            (TextSelection.collapsed(offset: m.textStart + 3), 'in the text'),
            (TextSelection.collapsed(offset: lineEnd), 'at the line end'),
            (
              TextSelection(baseOffset: m.start, extentOffset: lineEnd),
              'over the whole line',
            ),
          ]) {
            await rig.focus(tester);
            await rig.select(tester, selection);
            expect(rig.focused(tester), isTrue);
            for (var i = m.start; i < m.end; i++) {
              expect(
                wi305Invisible(rig.drawnStyleAt(tester, i)),
                isTrue,
                reason:
                    'marker code unit $i of ${m.kind} stays hidden $where '
                    '(${rig.drawnStyleAt(tester, i)})',
              );
            }
            final text = wi305GlyphRect(tester, rig, m.textStart);
            wi305ElementOnLine(tester, glyphOf(m), text, '${m.kind} glyph');
            expect(
              text.left - left,
              closeTo(starts[m.start]!, wi305Eps),
              reason: 'the text of ${m.kind} stays put $where',
            );
          }
        }
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC4 item line heights', () {
    testWidgets(
      'a task first line is 44 tall with its checkbox centred and a bullet line has the body line height with no gap between items',
      (tester) async {
        const person =
            'Lead\n' // the first line is laid out shorter; never measured
            'Top\n'
            '- [ ] Task one\n'
            '- [x] Task two\n'
            'Mid\n'
            '- Bullet one\n'
            '- Bullet two\n'
            'End\n'
            'Z\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        double top(String needle) =>
            wi305GlyphRect(tester, rig, wi305At(person, needle)).top;

        final body = top('Z') - top('End');
        expect(body, greaterThan(10), reason: 'a body line pitch');
        expect(
          top('Mid') - top('Top'),
          closeTo(body + 2 * MobileMarkdownStyles.taskRowHeight, wi305Eps),
          reason: 'two tasks are 44 tall each, with no gap between them',
        );
        expect(
          top('End') - top('Mid'),
          closeTo(3 * body, wi305Eps),
          reason: 'bullet lines take the body line height, with no gap',
        );

        // The checkbox is centred on its 44 tall line, which starts where
        // the body line above it ends.
        final firstTop = wi305GlyphRect(tester, rig, wi305At(person, 'Top'));
        for (final (k, needle) in [(0, 'Task one'), (1, 'Task two')]) {
          final lineTop =
              firstTop.bottom + k * MobileMarkdownStyles.taskRowHeight;
          final text = wi305GlyphRect(tester, rig, wi305At(person, needle));
          final box = wi305RectOf(
            tester,
            wi305ElementOnLine(tester, wi305Checkboxes(), text, 'checkbox'),
          );
          expect(
            box.center.dy,
            closeTo(lineTop + MobileMarkdownStyles.taskRowHeight / 2, wi305Eps),
            reason: '$needle checkbox centred on its line',
          );
          expect(box.height, closeTo(22, wi305Eps));
        }
      },
      variant: _ios,
    );
  });

  group('AC10 caret clamp', () {
    testWidgets(
      'a tap on a bullet glyph a number or a quote bar or in a marker area puts the caret at the item text start',
      (tester) async {
        const person =
            'Lead\n'
            '- Eggs here\n'
            '7. Milk here\n'
            '> Quote here\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final left = wi305ContentLeft(tester, rig, 0);
        final bullet = _markerOf(person, 'Eggs');
        final number = _markerOf(person, 'Milk');
        final quote = _markerOf(person, 'Quote');

        Rect lineOf(ListMarker m) => wi305GlyphRect(tester, rig, m.textStart);
        final bulletGlyph = wi305RectOf(
          tester,
          wi305ElementOnLine(
            tester,
            wi305Glyphs(MobileMarkdownStyles.bulletGlyph),
            lineOf(bullet),
            'bullet',
          ),
        );
        final numberGlyph = wi305RectOf(
          tester,
          wi305ElementOnLine(
            tester,
            wi305Glyphs('7.'),
            lineOf(number),
            'number',
          ),
        );
        final bar = wi305RectOf(
          tester,
          wi305ElementOnLine(
            tester,
            wi305QuoteBars(),
            lineOf(quote),
            'quote bar',
          ),
        );
        final gap = lineOf(bullet).left - 2;

        for (final (point, m, what) in [
          (bulletGlyph.center, bullet, 'the bullet glyph'),
          (Offset(gap, lineOf(bullet).center.dy), bullet, 'the marker gap'),
          (Offset(left + 2, lineOf(bullet).center.dy), bullet, 'line start'),
          (numberGlyph.center, number, 'the number'),
          (Offset(bar.left + 1, lineOf(quote).center.dy), quote, 'the bar'),
        ]) {
          await rig.caret(tester, 2);
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            rig.editor.fieldSelection(tester),
            TextSelection.collapsed(offset: m.textStart),
            reason: 'a tap on $what',
          );
        }
        expect(rig.focused(tester), isTrue, reason: 'a tap gives focus');
        expect(rig.contentChanges, isEmpty, reason: 'a clamp edits nothing');
      },
      variant: _ios,
    );

    testWidgets(
      'the arrow keys step over a marker between the line above and the item text start',
      (tester) async {
        const person =
            'Intro\n'
            '- Eggs\n'
            '  - [ ] Milk\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        final eggs = _markerOf(person, 'Eggs');
        final milk = _markerOf(person, 'Milk');
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 'Intro'.length);

        await wi305Key(tester, LogicalKeyboardKey.arrowRight);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: eggs.textStart),
          reason: 'right from the end of the line above lands at text start',
        );
        await wi305Key(tester, LogicalKeyboardKey.arrowLeft);
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 'Intro'.length),
          reason: 'left from the text start goes to the end of the line above',
        );

        final eggsEnd = person.indexOf('\n', eggs.start);
        await rig.caret(tester, eggsEnd);
        await wi305Key(tester, LogicalKeyboardKey.arrowRight);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: milk.textStart),
          reason: 'right onto a nested task lands at its text start',
        );
        await wi305Key(tester, LogicalKeyboardKey.arrowLeft);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: eggsEnd),
          reason: 'left from a nested task text start',
        );
        expect(rig.contentChanges, isEmpty, reason: 'a clamp edits nothing');
      },
      variant: _ios,
    );

    testWidgets(
      'the left arrow at the text start of an item on the first line keeps the caret there',
      (tester) async {
        const person = '- Eggs\nTail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 2);

        await wi305Key(tester, LogicalKeyboardKey.arrowLeft);

        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 2),
        );
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'programmatic writes are clamped a range start inside a marker goes to the line start and an end inside a marker to the text start',
      (tester) async {
        const person =
            'Intro\n'
            '- Eggs\n'
            '> Quote\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        final eggs = _markerOf(person, 'Eggs');
        final quote = _markerOf(person, 'Quote');
        final controller = rig.controller(tester);

        // A collapsed caret written inside a marker (a tap, a slot write).
        controller.selection = TextSelection.collapsed(offset: eggs.start + 1);
        await tester.pump();
        expect(
          controller.selection,
          TextSelection.collapsed(offset: eggs.textStart),
          reason: 'selection setter',
        );
        controller.value = TextEditingValue(
          text: person,
          selection: TextSelection.collapsed(offset: quote.start + 1),
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection.collapsed(offset: quote.textStart),
          reason: 'value setter',
        );
        controller.value = TextEditingValue(
          text: person,
          selection: TextSelection.collapsed(offset: quote.start),
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection.collapsed(offset: quote.textStart),
          reason: 'a caret at an item line start',
        );

        // A range: the start edge inside a marker goes to the line start,
        // the end edge inside a marker to the text start; the direction
        // stays.
        controller.selection = TextSelection(
          baseOffset: eggs.start + 1,
          extentOffset: quote.start + 1,
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection(baseOffset: eggs.start, extentOffset: quote.textStart),
          reason: 'forward range',
        );
        controller.selection = TextSelection(
          baseOffset: quote.start + 1,
          extentOffset: eggs.start + 1,
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection(baseOffset: quote.textStart, extentOffset: eggs.start),
          reason: 'backward range keeps its direction',
        );
        // Edges at the boundaries stay.
        controller.selection = TextSelection(
          baseOffset: eggs.start,
          extentOffset: quote.textStart,
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection(baseOffset: eggs.start, extentOffset: quote.textStart),
        );
        expect(controller.text, person, reason: 'a clamp never edits text');
        expect(rig.contentChanges, isEmpty, reason: 'a clamp edits nothing');
      },
      variant: _ios,
    );
  });

  group('AC11 marker Backspace', () {
    for (final (name, line, expected) in [
      (
        'Backspace at the text start of a bullet item removes its whole marker as one content change',
        '- Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of a numbered item removes its whole marker as one content change',
        '12. Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of an open task removes its whole marker as one content change',
        '- [ ] Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of a done task removes its whole marker as one content change',
        '* [x] Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of a quote line removes its whole marker as one content change',
        '> Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of a nested item removes its marker and indentation as one content change',
        '    - Eggs',
        'Eggs',
      ),
      (
        'Backspace at the text start of a tab nested task removes its marker and indentation as one content change',
        '\t- [ ] Eggs',
        'Eggs',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final person = 'Intro\n$line\nTail\n';
        final rig = await pumpLivePreview(tester, person: person);
        final m = _markerAt(person, 'Intro\n'.length);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, m.textStart);
        rig.contentChanges.clear();

        await wi305Backspace(tester, rig);

        final after = 'Intro\n$expected\nTail\n';
        expect(rig.text(tester), after);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: m.start),
          reason: 'the caret stays before the text',
        );
        expect(rig.contentChanges, [after], reason: 'one content change');
        await rig.editor.advance(tester, wi305Debounce);
        expect(rig.editor.savedBodies(wi261TodayNote), [after]);
      }, variant: _ios);
    }

    testWidgets(
      'Backspace elsewhere deletes one character and a held Backspace after a marker removal joins the line above',
      (tester) async {
        const person = 'Intro\n- Eggs\nPlain\n';
        final rig = await pumpLivePreview(tester, person: person);
        final m = _markerOf(person, 'Eggs');
        await rig.attachKeyboard(tester);

        // Inside an item's text: one character.
        await rig.focusAt(tester, m.textStart + 2);
        rig.contentChanges.clear();
        await wi305Backspace(tester, rig);
        expect(rig.text(tester), 'Intro\n- Egs\nPlain\n');
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: m.textStart + 1),
        );

        // At a plain line's start: the line joins the one above.
        final plain = wi305At(rig.text(tester), 'Plain');
        await rig.caret(tester, plain);
        await wi305Backspace(tester, rig);
        expect(rig.text(tester), 'Intro\n- EgsPlain\n');

        // A held Backspace: the marker goes, then the next repeat deletes
        // the line break before the plain line as before.
        await rig.caret(tester, m.textStart);
        await wi305Backspace(tester, rig);
        expect(rig.text(tester), 'Intro\nEgsPlain\n');
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: m.start),
        );
        await wi305Backspace(tester, rig);
        expect(rig.text(tester), 'IntroEgsPlain\n');
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 'Intro'.length),
        );
        expect(rig.contentChanges, hasLength(4), reason: 'one per Backspace');
      },
      variant: _ios,
    );

    testWidgets(
      'a whole text replacement such as a paste passes through the marker Backspace formatter unchanged',
      (tester) async {
        const person = 'Intro\n- Eggs\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, _markerOf(person, 'Eggs').textStart);
        rig.contentChanges.clear();

        // The rig's type() is enterText of the whole field text.
        const pasted = 'Intro\n- Egg\n- Milk\n> Note\n';
        await rig.editor.type(tester, pasted);
        expect(rig.text(tester), pasted);
        const shorter = 'Intro\n-Eggs\n';
        await rig.editor.type(tester, shorter);
        expect(rig.text(tester), shorter);
        expect(rig.contentChanges, [pasted, shorter]);
      },
      variant: _ios,
    );
  });

  group('AC12 Return with both formatters', () {
    testWidgets(
      'a Return at the end of a task continues the list as one content change and a Backspace on the new item removes its marker',
      (tester) async {
        const person = 'Intro\n- [ ] Eggs';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, person.length);
        rig.contentChanges.clear();

        await wi305Return(tester, rig);
        const continued = '$person\n- [ ] ';
        expect(rig.text(tester), continued);
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: continued.length),
        );
        expect(rig.contentChanges, [continued], reason: 'Return: one change');

        await wi305Backspace(tester, rig);
        const ended = '$person\n';
        expect(rig.text(tester), ended);
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: ended.length),
        );
        expect(rig.contentChanges, [
          continued,
          ended,
        ], reason: 'marker Backspace: one more change');
      },
      variant: _ios,
    );
  });

  group('AC13 composing', () {
    testWidgets(
      'while the IME composes a caret inside a marker is left where the platform put it',
      (tester) async {
        const person = 'Intro\n- Eggs\n- Milk\n';
        final rig = await pumpLivePreview(tester, person: person);
        final eggs = _markerOf(person, 'Eggs');
        final milk = _markerOf(person, 'Milk');
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 2);

        // Control: a platform update with no composing range is clamped.
        await wi305Send(tester, person, eggs.start + 1);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: eggs.textStart),
          reason: 'clamped without composing',
        );

        await wi305Send(
          tester,
          person,
          milk.start + 1,
          composing: TextRange(start: milk.start, end: milk.textStart),
        );
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: milk.start + 1),
          reason: 'not clamped while composing',
        );
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);

        // The write that ends composing (same text and caret, no composing
        // range) is clamped: the caret leaves the marker.
        await wi305Send(tester, person, milk.start + 1);
        expect(
          rig.editor.fieldSelection(tester),
          TextSelection.collapsed(offset: milk.textStart),
          reason: 'clamped once composing ends',
        );
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'while the IME composes a Backspace at an item text start deletes only one code unit',
      (tester) async {
        const person = 'Intro\n- Eggs\n- Milk\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);

        // Control: no composing range, the whole marker goes.
        final eggs = _markerOf(person, 'Eggs');
        await rig.focusAt(tester, eggs.textStart);
        rig.contentChanges.clear();
        await wi305Backspace(tester, rig);
        const once = 'Intro\nEggs\n- Milk\n';
        expect(rig.text(tester), once, reason: 'marker Backspace');

        final milk = _markerOf(once, 'Milk');
        await rig.caret(tester, milk.textStart);
        await wi305Send(
          tester,
          once,
          milk.textStart,
          composing: TextRange(start: milk.textStart, end: milk.textStart + 2),
        );
        await wi305Backspace(
          tester,
          rig,
          composing: TextRange(
            start: milk.textStart - 1,
            end: milk.textStart + 1,
          ),
        );
        expect(
          rig.text(tester),
          'Intro\nEggs\n-Milk\n',
          reason: 'only the one code unit goes while composing',
        );
        expect(rig.contentChanges, hasLength(2));
      },
      variant: _ios,
    );
  });
}
