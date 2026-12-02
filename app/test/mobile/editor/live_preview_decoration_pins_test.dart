// WI #305 (Spec #299 Reqs 6, 11, 12; rulings D8, D11, D17): contracts of the
// decoration layer and the caret clamp that the AC tests leave open: the
// layer's taps never take the field's focus away (an iPad mouse), its
// viewport clip follows the field when the keyboard goes down and clips the
// band above the first line, the clamp acts inside every marker form and
// leaves other carets and affinities alone, and a task's checkbox is
// centred on its 44 tall line at 200 percent text and on an iPad.
//
// Every test pumps the real editor on Today through the live-preview rig
// (D11).
//
// Invented note text only.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/list_markers.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/long_note_fixtures.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/wi305_list_decorations.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// [count] open tasks, one per line.
String _tasks(int count) =>
    [for (var i = 0; i < count; i++) '- [ ] Task number $i\n'].join();

void main() {
  holdFontFetches();

  group('AC5 a checkbox tap never takes the field focus away', () {
    testWidgets(
      'a mouse tap on a checkbox target keeps the field focused while a mouse tap elsewhere takes the focus away',
      (tester) async {
        final person = _tasks(4);
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 8);
        rig.contentChanges.clear();
        expect(rig.focused(tester), isTrue);

        // The control: an iPad mouse click outside the field unfocuses it.
        final outside = tester.getTopLeft(rig.field) - const Offset(0, 30);
        final away = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await away.addPointer(location: outside);
        await away.down(outside);
        await away.up();
        await tester.pump();
        expect(
          rig.focused(tester),
          isFalse,
          reason: 'a mouse click outside the editor field unfocuses it',
        );
        await rig.focusAt(tester, 8);
        expect(rig.focused(tester), isTrue);

        await tester.tap(
          find.byKey(wi305TaskKey(2)),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();

        expect(rig.contentChanges, hasLength(1), reason: 'the task toggled');
        expect(
          rig.focused(tester),
          isTrue,
          reason: 'a click on the layer counts as a click on the field',
        );
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: 8),
        );
      },
      variant: _ios,
    );
  });

  group('AC9 the layer is clipped to the field viewport', () {
    testWidgets(
      'a checkbox target scrolled above the viewport takes no tap in the band above the first line',
      (tester) async {
        final person = _tasks(60);
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        scrollable.position.jumpTo(MobileMarkdownStyles.taskRowHeight * 3 + 30);
        await tester.pump();
        await tester.pump();
        rig.contentChanges.clear();

        final viewport = tester.getRect(rig.editable);
        final layer = tester.getRect(wi305Layer());
        expect(
          layer.top,
          lessThan(viewport.top - 1),
          reason: 'the layer reaches above the field viewport',
        );
        final probe = Offset(viewport.left + 11, layer.top + 1);
        final hit = [
          for (var line = 0; line < 60; line++)
            if (find.byKey(wi305TaskKey(line)).evaluate().isNotEmpty &&
                tester.getRect(find.byKey(wi305TaskKey(line))).contains(probe))
              line,
        ];
        expect(hit, hasLength(1), reason: 'a target spans the probe point');
        final rect = tester.getRect(find.byKey(wi305TaskKey(hit.single)));
        expect(
          rect.center.dy,
          lessThan(viewport.top),
          reason: 'the target is scrolled mostly out of the view',
        );

        await tester.tapAt(probe);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(rig.contentChanges, isEmpty, reason: 'the tap toggled nothing');
        expect(rig.text(tester), person);

        // A target in view takes a tap, from the same layer.
        final inView = [
          for (var line = 0; line < 60; line++)
            if (find.byKey(wi305TaskKey(line)).evaluate().isNotEmpty &&
                viewport.contains(
                  tester.getCenter(find.byKey(wi305TaskKey(line))),
                ))
              line,
        ];
        expect(inView, isNotEmpty);
        await tester.tap(find.byKey(wi305TaskKey(inView.first)));
        await tester.pump();
        expect(rig.contentChanges, hasLength(1));
      },
      variant: _ios,
    );

    testWidgets(
      'a checkbox target below the view takes a tap once the keyboard going down brings it into view',
      (tester) async {
        final person = _tasks(60);
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        await rig.editor.keyboardUp(tester);
        final shortBottom = tester.getRect(rig.editable).bottom;

        await rig.editor.keyboardDown(tester);
        await tester.pump();
        final tallBottom = tester.getRect(rig.editable).bottom;
        expect(
          tallBottom,
          greaterThan(shortBottom + 100),
          reason: 'the field grew when the keyboard went down',
        );
        rig.contentChanges.clear();

        // A task whose checkbox now sits in the space the keyboard held.
        final exposed = [
          for (var line = 0; line < 60; line++)
            if (find.byKey(wi305TaskKey(line)).evaluate().isNotEmpty &&
                tester.getCenter(find.byKey(wi305TaskKey(line))).dy >
                    shortBottom + 10 &&
                tester.getCenter(find.byKey(wi305TaskKey(line))).dy <
                    tallBottom - 10)
              line,
        ];
        expect(exposed, isNotEmpty, reason: 'tasks fill the exposed space');
        final line = exposed.first;

        await tester.tap(find.byKey(wi305TaskKey(line)));
        await tester.pump();

        expect(rig.contentChanges, hasLength(1), reason: 'the tap toggled');
        expect(rig.text(tester).split('\n')[line], '- [x] Task number $line');
      },
      variant: _ios,
    );
  });

  group('AC10 the clamp acts inside every marker form', () {
    for (final (name, lines) in [
      (
        'a caret written at any offset of the marker of a dash bullet goes to the item text start',
        ['- Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a star bullet goes to the item text start',
        ['* Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a plus bullet goes to the item text start',
        ['+ Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a quote goes to the item text start',
        ['> Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a numbered item goes to the item text start',
        ['7. Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a numbered item of zero and nine goes to the item text start',
        ['09. Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of an open task goes to the item text start',
        ['- [ ] Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a done task goes to the item text start',
        ['- [x] Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a done task with a capital X goes to the item text start',
        ['- [X] Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a nested bullet goes to the item text start',
        ['- Lead', '  - Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a tab nested bullet goes to the item text start',
        ['- Lead', '\t- Eggs here'],
      ),
      (
        'a caret written at any offset of the marker of a nested numbered task goes to the item text start',
        ['1. Lead', '   - [x] Eggs here'],
      ),
    ]) {
      testWidgets(name, (tester) async {
        final person = ['Lead in', ...lines, 'Tail'].join('\n');
        final rig = await pumpLivePreview(tester, person: person);
        final controller = rig.controller(tester);
        final marker = listMarkers(person)
            .lastWhere((m) => person.substring(m.textStart).startsWith('Eggs'));
        expect(marker.textStart - marker.start, greaterThan(1));
        expect(
          person.substring(marker.textStart),
          startsWith('Eggs here'),
          reason: 'the item is the one under test',
        );

        for (var o = marker.start; o < marker.textStart; o++) {
          controller.selection = const TextSelection.collapsed(offset: 0);
          await tester.pump();
          controller.selection = TextSelection.collapsed(offset: o);
          await tester.pump();
          expect(
            controller.selection,
            TextSelection.collapsed(offset: marker.textStart),
            reason: 'a caret written at $o of ${marker.textStart}',
          );
        }
        expect(controller.text, person);
        expect(rig.contentChanges, isEmpty);
      }, variant: _ios);
    }

    testWidgets(
      'a caret in plain text and a caret at a line start that is not an item keep their place and affinity',
      (tester) async {
        const person =
            'Lead in\n'
            'Plain 5. text - [x] here\n'
            '- Eggs here\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        final controller = rig.controller(tester);
        final plain = person.indexOf('Plain');
        final eggs = listMarkers(person).single;

        for (final o in [
          plain,
          plain + 1,
          plain + 8,
          plain + 15,
          eggs.textStart + 2,
          person.length,
        ]) {
          controller.selection = const TextSelection.collapsed(offset: 0);
          await tester.pump();
          for (final affinity in TextAffinity.values) {
            controller.selection = TextSelection.collapsed(
              offset: o,
              affinity: affinity,
            );
            await tester.pump();
            expect(
              controller.selection,
              TextSelection.collapsed(offset: o, affinity: affinity),
              reason: 'a caret at $o ($affinity) stays as written',
            );
          }
        }
      },
      variant: _ios,
    );

    testWidgets(
      'a caret written upstream at an item text start goes downstream and a range ending there or a caret elsewhere keeps its affinity',
      (tester) async {
        const person =
            'Lead in\n'
            '- Eggs here\n'
            '- Milk here\n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        final controller = rig.controller(tester);
        final eggs = listMarkers(person).first;
        final milk = listMarkers(person).last;

        controller.selection = TextSelection.collapsed(
          offset: eggs.textStart,
          affinity: TextAffinity.upstream,
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection.collapsed(offset: eggs.textStart),
          reason: 'downstream at the text start',
        );

        // A caret right after the text start, upstream, stays upstream.
        controller.selection = TextSelection.collapsed(
          offset: eggs.textStart + 1,
          affinity: TextAffinity.upstream,
        );
        await tester.pump();
        expect(
          controller.selection,
          TextSelection.collapsed(
            offset: eggs.textStart + 1,
            affinity: TextAffinity.upstream,
          ),
        );

        // A range ending at a text start is left as it is.
        final range = TextSelection(
          baseOffset: 3,
          extentOffset: milk.textStart,
          affinity: TextAffinity.upstream,
        );
        controller.selection = range;
        await tester.pump();
        expect(
          controller.selection,
          range,
          reason: 'a range keeps its affinity',
        );
      },
      variant: _ios,
    );
  });

  group('AC4 a task checkbox is centred on its line', () {
    for (final (name, size, scale) in [
      (
        'a task first line holds its checkbox at the vertical centre on an iPad',
        MobileSize.iPad,
        null as double?,
      ),
      (
        'a task first line holds its checkbox at the vertical centre at 200 percent text',
        MobileSize.iPhone,
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        const person =
            'Lead\n'
            'Top\n'
            '- [ ] Task one\n'
            '- [x] Task two\n'
            '- [ ] Task three\n'
            'End\n'
            'Z\n';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          size: size,
          textScale: scale,
        );
        await rig.unfocus(tester);
        double top(String needle) =>
            wi305GlyphRect(tester, rig, wi305At(person, needle)).top;
        final body = top('Z') - top('End');
        final row = math.max(MobileMarkdownStyles.taskRowHeight, body);
        final firstTop = wi305GlyphRect(tester, rig, wi305At(person, 'Top'));
        for (final (k, needle) in [
          (0, 'Task one'),
          (1, 'Task two'),
          (2, 'Task three'),
        ]) {
          final lineTop = firstTop.bottom + k * row;
          final text = wi305GlyphRect(tester, rig, wi305At(person, needle));
          final box = wi305RectOf(
            tester,
            wi305ElementOnLine(tester, wi305Checkboxes(), text, 'checkbox'),
          );
          expect(
            box.center.dy,
            closeTo(lineTop + row / 2, wi305Eps),
            reason: '$needle checkbox centred on its line',
          );
          final target = tester.getRect(find.byKey(wi305TaskKey(2 + k)));
          expect(target.center.dy, closeTo(box.center.dy, wi305Eps));
        }
      }, variant: _ios);
    }
  });

  group('AC2 item text colours and quote bars', () {
    testWidgets(
      'item text is drawn in the read view colours and a quote bar spans every wrapped line and an empty quote line',
      (tester) async {
        final long = List.filled(14, 'wrapping quoted words').join(' ');
        final person =
            'Lead\n'
            '- Bullet words\n'
            '- [ ] Open words\n'
            '- [x] Done words\n'
            '> $long\n'
            '> \n'
            'Tail\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final styles = rig.styles(tester);
        Color? colorOf(String needle) =>
            rig.drawnStyleAt(tester, wi305At(person, needle)).color;

        expect(colorOf('Open words'), styles.taskText(done: false).color);
        expect(colorOf('Done words'), styles.taskText(done: true).color);
        expect(colorOf('wrapping'), styles.quoteText.color);
        expect(
          colorOf('Done words'),
          isNot(colorOf('Open words')),
          reason: 'a done task reads differently from an open one',
        );
        expect(
          rig.drawnStyleAt(tester, wi305At(person, 'Done words')).decoration,
          anyOf(isNull, TextDecoration.none),
          reason: 'no strikethrough',
        );

        // The bar of the wrapped quote spans its first line to its last.
        final quote = listMarkers(person)
            .firstWhere((m) => m.kind == ListMarkerKind.quote);
        final lineEnd = person.indexOf('\n', quote.start);
        final first = wi305GlyphRect(tester, rig, quote.textStart);
        final last = wi305GlyphRect(tester, rig, lineEnd - 1);
        expect(
          last.top - first.top,
          greaterThan(first.height),
          reason: 'the quote wraps onto more lines',
        );
        final bars = wi305Rects(
          tester,
          wi305QuoteBars(),
        ).where((r) => (r.top - first.top).abs() < wi305Eps * 2).toList();
        expect(bars, hasLength(1), reason: 'one bar starts at the first line');
        final bar = bars.single;
        expect(bar.top, closeTo(first.top, wi305Eps * 2));
        expect(bar.bottom, closeTo(last.bottom, wi305Eps * 2));

        // An empty quote line still draws its bar, one line tall.
        final empty = listMarkers(person).last;
        expect(empty.kind, ListMarkerKind.quote);
        expect(empty.textStart, empty.end);
        final line = wi305GlyphRect(tester, rig, empty.textStart - 1);
        final emptyBar = wi305RectOf(
          tester,
          wi305ElementOnLine(tester, wi305QuoteBars(), line, 'empty bar'),
        );
        expect(emptyBar.height, closeTo(line.height, wi305Eps * 2));
      },
      variant: _ios,
    );
  });

  group('AC14 the band of decorations reaches a screen either side', () {
    testWidgets(
      'with the long bullets note scrolled to its middle decorations are laid out for lines up to one screen above and below the view',
      (tester) async {
        final note = longNote(LongNoteKind.n2Bullets120k);
        final rig = await pumpLivePreview(tester, person: note.text);
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        final screen =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
        await tester.pump();
        await tester.pump();

        final view = tester.getRect(rig.field);
        final glyphs = wi305Rects(
          tester,
          wi305Glyphs(MobileMarkdownStyles.bulletGlyph),
        );
        final above = glyphs.map((g) => g.center.dy).where((y) => y < view.top);
        final below = glyphs
            .map((g) => g.center.dy)
            .where((y) => y > view.bottom);
        expect(
          above.reduce(math.min),
          lessThan(view.top - screen * 0.8),
          reason: 'a bullet is laid out most of a screen above the view',
        );
        expect(
          below.reduce(math.max),
          greaterThan(view.bottom + screen * 0.8),
          reason: 'a bullet is laid out most of a screen below the view',
        );
      },
      variant: _ios,
    );
  });
}
