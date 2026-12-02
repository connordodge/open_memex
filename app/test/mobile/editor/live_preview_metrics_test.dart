// WI #304 (Spec #299 Reqs 6, 7, 9; ledger L3, L11): line and caret metrics
// of the live-preview field. Measured in the pumped editor field (its strut
// and the theme's even leading) through the live-preview rig: line pitches
// from the tops of body glyphs on consecutive lines, never from bare
// TextPainter spans. Geometry is compared with closeTo.
//
// Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Below this a drawn range counts as zero width.
const _zero = 0.5;

/// Geometry tolerance.
const _eps = 0.01;

int _at(String text, String needle, {int from = 0}) {
  final i = text.indexOf(needle, from);
  expect(i, isNonNegative, reason: '"$needle" is in the text');
  return i;
}

void _expectSameBoxes(List<TextBox> got, List<TextBox> want, String when) {
  expect(got, hasLength(want.length), reason: 'box count $when');
  for (var i = 0; i < want.length; i++) {
    expect(got[i].left, closeTo(want[i].left, _eps), reason: 'box $i $when');
    expect(got[i].top, closeTo(want[i].top, _eps), reason: 'box $i $when');
    expect(got[i].right, closeTo(want[i].right, _eps), reason: 'box $i $when');
    expect(
      got[i].bottom,
      closeTo(want[i].bottom, _eps),
      reason: 'box $i $when',
    );
  }
}

void main() {
  holdFontFetches();

  group('AC9 a caret in plain words changes no layout', () {
    testWidgets(
      'with focus a caret in plain words of a paragraph leaves every line box of the field unchanged',
      (tester) async {
        const person =
            'Hi **bold** you\n'
            '# Heading\n'
            'Few `code` words\n'
            'See [[Garden plan]]\n'
            'Last line\n';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          titles: const {'01M6304GARDEN00000000000A1': 'Garden plan'},
        );
        final bold = _at(person, '**bold**');
        await rig.focusAt(tester, bold + 4);
        expect(
          rig.widthOf(tester, bold, bold + 2),
          greaterThan(_zero),
          reason: 'markup shows while the caret is in its token',
        );
        await rig.unfocus(tester);
        expect(
          rig.widthOf(tester, bold, bold + 2),
          lessThan(_zero),
          reason: 'markup is hidden without focus',
        );
        final before = rig.allBoxes(tester);

        for (final (caret, where) in [
          (1, 'in Hi, on the line of a bold token'),
          (_at(person, 'words') + 2, 'in words, on the line of a code span'),
          (_at(person, 'See') + 1, 'in See, on the line of a wikilink'),
          (_at(person, 'Last') + 2, 'in a line with no tokens'),
        ]) {
          await rig.focusAt(tester, caret);
          expect(rig.focused(tester), isTrue, reason: where);
          _expectSameBoxes(rig.allBoxes(tester), before, where);
        }
      },
      variant: _ios,
    );
  });

  group('AC11 line heights', () {
    for (final (scale, name) in [
      (
        null,
        'a line holding hidden markup is as tall as the same line without markup',
      ),
      (
        2.0,
        'a line holding hidden markup is as tall as the same line without markup at 200 percent text scale',
      ),
    ]) {
      testWidgets(name, (tester) async {
        // Each marked-up line is followed by its text without markup, then
        // a body line, so both pitches are read between body glyphs.
        const pairs = [
          ('**Hi** you', 'Hi you'),
          ('Hi _you_', 'Hi you'),
          ('A `code` x', 'A code x'),
          ('[Go](https://example.org)', 'Go'),
          // Short: never wraps, even at 200 percent text scale.
          ('[[Garden]]', 'Garden'),
          ('~~Old~~ new', 'Old new'),
        ];
        final person = [
          'Lead', // the first line is laid out shorter; never measured
          'Top',
          for (final (marked, plain) in pairs) ...[marked, plain, 'Gap'],
          'Bottom',
          '',
        ].join('\n');
        final rig = await pumpLivePreview(
          tester,
          person: person,
          titles: const {'01M6304GARDEN00000000000A1': 'Garden'},
          textScale: scale,
        );
        final stars = _at(person, '**Hi**');
        await rig.focusAt(tester, stars + 3);
        expect(
          rig.widthOf(tester, stars, stars + 2),
          greaterThan(_zero),
          reason: 'the markup shows while the caret is in its token',
        );
        await rig.unfocus(tester);
        expect(
          rig.widthOf(tester, stars, stars + 2),
          lessThan(_zero),
          reason: 'the markup is hidden',
        );

        // The start offset of every line.
        final starts = <int>[0];
        for (var i = 0; i < person.length - 1; i++) {
          if (person[i] == '\n') starts.add(i + 1);
        }
        // Line k's pitch: the top of the first glyph of line k + 1 minus
        // that of line k. The first glyph of a marked line may be hidden,
        // so pitches are read between the plain lines around it.
        for (var p = 0; p < pairs.length; p++) {
          final marked = 2 + 3 * p;
          final plain = marked + 1;
          final above = rig.glyphTop(tester, starts[marked - 1]);
          final plainTop = rig.glyphTop(tester, starts[plain]);
          final below = rig.glyphTop(tester, starts[plain + 1]);
          // Lines above the marked one are body lines of one pitch.
          final markedPitch = plainTop - above - (below - plainTop);
          final plainPitch = below - plainTop;
          expect(
            markedPitch,
            closeTo(plainPitch, _eps),
            reason: '"${pairs[p].$1}" is as tall as "${pairs[p].$2}"',
          );
        }
      }, variant: _ios);
    }

    for (final (scale, name) in [
      (
        null,
        'a heading line is as tall as the read view heading line of its level',
      ),
      (
        2.0,
        'a heading line is as tall as the read view heading line of its level at 200 percent text scale',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final person = [
          'Lead', // the first line is laid out shorter; never measured
          'A0',
          for (var level = 1; level <= 6; level++) ...[
            '${'#' * level} Head',
            'B$level',
          ],
          'Y',
          'Z',
          '',
        ].join('\n');
        final rig = await pumpLivePreview(
          tester,
          person: person,
          textScale: scale,
        );
        await rig.unfocus(tester);
        final styles = rig.styles(tester);
        final scaler = MediaQuery.textScalerOf(tester.element(rig.editable));

        final bodyPitch =
            rig.glyphTop(tester, _at(person, 'Z')) -
            rig.glyphTop(tester, _at(person, 'Y'));
        var previous = _at(person, 'A0');
        for (var level = 1; level <= 6; level++) {
          final next = _at(person, 'B$level');
          final headingPitch =
              rig.glyphTop(tester, next) -
              rig.glyphTop(tester, previous) -
              bodyPitch;
          // The read view draws a heading as one Text in its level style.
          final readView = TextPainter(
            text: TextSpan(text: 'Head', style: styles.heading(level)),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
          )..layout();
          expect(
            headingPitch,
            closeTo(readView.height, 0.5),
            reason: 'h$level line height',
          );
          readView.dispose();
          previous = next;
        }
      }, variant: _ios);
    }
  });

  group('AC11 body line pitch per layout', () {
    for (final (size, scale, name) in [
      (
        MobileSize.iPhone,
        null,
        'a body line is as tall as the read view body line on the iPhone',
      ),
      (
        MobileSize.iPad,
        null,
        'a body line is as tall as the read view body line on the iPad',
      ),
      (
        MobileSize.iPhone,
        2.0,
        'a body line is as tall as the read view body line at 200 percent text scale',
      ),
    ]) {
      testWidgets(name, (tester) async {
        const person = 'Lead\nAlpha\nBeta\nGamma\nDelta\n';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          size: size,
          textScale: scale,
        );
        await rig.unfocus(tester);
        final styles = rig.styles(tester);
        expect(
          (styles.wide, styles.large),
          (size == MobileSize.iPad, scale != null),
          reason: 'the layout under test',
        );
        final scaler = MediaQuery.textScalerOf(tester.element(rig.editable));

        // The read view draws a body line as a Text in the layout's body.
        final readView = TextPainter(
          text: TextSpan(text: 'Beta', style: styles.body),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        for (final (from, to) in [
          ('Alpha', 'Beta'),
          ('Beta', 'Gamma'),
          ('Gamma', 'Delta'),
        ]) {
          expect(
            rig.glyphTop(tester, _at(person, to)) -
                rig.glyphTop(tester, _at(person, from)),
            closeTo(readView.height, 0.5),
            reason: 'the pitch from $from to $to',
          );
        }
        readView.dispose();
      }, variant: _ios);
    }
  });

  group('AC12 caret height', () {
    testWidgets(
      'the caret on a heading line is taller than the caret on a body line',
      (tester) async {
        const person = '# Big title\nbody words here\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.focusAt(tester, _at(person, 'title') + 2);
        final heading = rig.caretRect(tester).height;
        await rig.focusAt(tester, _at(person, 'words') + 2);
        final body = rig.caretRect(tester).height;
        expect(heading, greaterThan(body + 1));
        await rig.focusAt(tester, _at(person, 'Big'));
        expect(
          rig.caretRect(tester).height,
          closeTo(heading, _eps),
          reason: 'anywhere on the heading line',
        );
      },
      variant: _ios,
    );
  });
}
