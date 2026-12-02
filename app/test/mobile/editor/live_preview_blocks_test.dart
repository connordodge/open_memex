// WI #306 (Spec #299 Reqs 4, 8, 16; rulings D11, D13): the live-preview
// editor's fenced code blocks, horizontal rules, transclusion lines and
// non-image Attachment lines.
//
// - AC1: without the caret in it, a fenced code block draws its lines in
//   the read view's code text (mono) with the read view's code box drawn
//   behind them, both fence lines hidden (zero width).
// - AC2: with the caret or a selection on any line from the opening to the
//   closing fence, both fence lines show in fg2.
// - AC3: a rule line draws the read view's rule (line2) with its characters
//   hidden, and shows them while the caret is on the line.
// - AC10: a non-image Attachment line shows link-style text, never a file
//   row.
// - AC11: a transclusion line shows an excerpt glyph, then the title in the
//   wikilink style, with `![[`, `#^id` and `]]` hidden; its raw line while
//   the caret touches it. One line, no excerpt content.
// - D11: the code box, the rule and the excerpt glyph take no presses (hit
//   probes on those rows reach the field).
//
// Every test pumps the real editor on Today through the live-preview rig
// (D11). Drawn boxes, rules and glyphs are read from recorded paint calls
// (wi306_blocks.dart), geometry from the pumped field's own boxes.
//
// Invented note text only.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/mobile/read/read_blocks.dart'
    show ReadSpanKind;
import 'package:open_memex_app/src/mobile/read/read_image.dart'
    show ReadFileRow;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/wi305_list_decorations.dart';
import '../../support/wi306_blocks.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Below this a drawn range counts as zero width.
const _zero = 0.5;

/// The offset of the first [needle] in [text] at or after [from].
int _at(String text, String needle, {int from = 0}) =>
    wi305At(text, needle, from: from);

/// The drawn width of one plain body glyph.
double _unit(WidgetTester tester, LivePreviewRig rig) =>
    rig.widthOf(tester, 0, 1);

void _expectHidden(
  WidgetTester tester,
  LivePreviewRig rig,
  int start,
  int end,
  String what,
) {
  expect(
    rig.widthOf(tester, start, end),
    lessThan(_zero),
    reason: '$what is drawn at zero width',
  );
}

void _expectShown(
  WidgetTester tester,
  LivePreviewRig rig,
  int start,
  int end,
  String what,
) {
  expect(
    rig.widthOf(tester, start, end),
    greaterThan(_unit(tester, rig) * (end - start) * 0.5),
    reason: '$what is drawn at its width',
  );
}

void _expectFg2(LivePreviewRig rig, WidgetTester tester, int start, int end) {
  for (var i = start; i < end; i++) {
    expect(
      rig.drawnStyleAt(tester, i).color,
      OmColors.fg2,
      reason: 'revealed markup at $i draws in fg2',
    );
  }
}

/// A note with one fenced code block between two plain lines.
const _fenced =
    'Top words here\n'
    'Before the code\n'
    '```dart\n'
    'let x = 1;\n'
    'let y = 2;\n'
    '```\n'
    'After the code\n';

/// The ops drawing the read view's code box fill (surface3) among [ops].
List<Wi306Op> _codeFills(List<Wi306Op> ops) => [
  for (final op in ops)
    if (!op.stroke && !op.isParagraph && op.colored(OmColors.surface3)) op,
];

/// The rules drawn among [ops]: thin line2 marks at least [minWidth] wide.
List<Wi306Op> _rules(List<Wi306Op> ops, double minWidth) => [
  for (final op in ops)
    if (!op.isParagraph &&
        op.colored(OmColors.line2) &&
        op.rect.height <= 3 &&
        op.rect.width >= minWidth)
      op,
];

/// The draws (other than the field's paragraph [field]) whose area lies on
/// the row [row] and right of [left] and at or left of [right].
List<Wi306Op> _drawnLeftOf(
  List<Wi306Op> ops,
  Wi306Op field,
  Rect row, {
  required double left,
  required double right,
}) => [
  for (final op in ops)
    if (op.index != field.index &&
        op.rect.width > 1 &&
        op.rect.height > 1 &&
        op.rect.height < row.height * 3 &&
        op.rect.center.dy >= row.top - wi306Eps &&
        op.rect.center.dy <= row.bottom + wi306Eps &&
        op.rect.left >= left - wi306Eps &&
        op.rect.right <= right + wi306Eps &&
        !(op.color != null && op.color!.a == 0))
      op,
];

void main() {
  holdFontFetches();

  group('AC1 fenced code without the caret', () {
    testWidgets(
      'without the caret in it a fenced code block draws its lines in mono over the code box with both fence lines hidden',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _fenced);
        await rig.unfocus(tester);
        final styles = rig.styles(tester);
        final code = styles.codeBlockText;

        final open = _at(_fenced, '```dart');
        final close = _at(_fenced, '```\n', from: open + 3);
        _expectHidden(tester, rig, open, open + 7, 'the opening fence');
        _expectHidden(tester, rig, close, close + 3, 'the closing fence');

        // The code lines draw in the read view's code text.
        final first = _at(_fenced, 'let x');
        final second = _at(_fenced, 'let y');
        for (final at in [first, second]) {
          for (var i = at; i < at + 'let x = 1;'.length; i++) {
            final s = rig.drawnStyleAt(tester, i);
            expect(s.fontFamily, code.fontFamily, reason: 'mono at $i');
            expect(s.fontSize, code.fontSize, reason: 'code size at $i');
            expect(s.color, code.color, reason: 'code colour at $i');
          }
        }
        // The plain lines around it keep the body.
        final body = rig.drawnStyleAt(tester, _at(_fenced, 'Before'));
        expect(body.fontFamily, isNot(code.fontFamily));

        // The read view's code box is drawn behind the code lines: one
        // surface3 fill (r8) covering both, inside the block's rows, drawn
        // before the field's text, ringed in line2.
        final ops = wi306Paint(tester);
        final before = wi305GlyphRect(tester, rig, _at(_fenced, 'Before'));
        final after = wi305GlyphRect(tester, rig, _at(_fenced, 'After'));
        final lineX = wi305GlyphRect(tester, rig, first);
        final lineY = wi305GlyphRect(
          tester,
          rig,
          second + 'let y = 2;'.length - 1,
        );
        final fills = [
          for (final op in _codeFills(ops))
            if (wi306Covers(op.rect, lineX) && wi306Covers(op.rect, lineY)) op,
        ];
        expect(fills, hasLength(1), reason: 'one code box behind the lines');
        final box = fills.single;
        expect(box.radius, moreOrLessEquals(8), reason: 'the box is r8');
        expect(
          box.rect.top,
          greaterThanOrEqualTo(before.bottom - wi306Eps),
          reason: 'the box starts below the line above the block',
        );
        expect(
          box.rect.bottom,
          lessThanOrEqualTo(after.top + wi306Eps),
          reason: 'the box ends above the line below the block',
        );
        final field = wi306FieldParagraph(ops, before);
        expect(
          box.index,
          lessThan(field.index),
          reason: 'the box is drawn behind the field text',
        );
        final rings = [
          for (final op in ops)
            if (!op.isParagraph &&
                op.colored(OmColors.line2) &&
                (op.rect.left - box.rect.left).abs() <= 1.5 &&
                (op.rect.right - box.rect.right).abs() <= 1.5 &&
                (op.rect.top - box.rect.top).abs() <= 1.5 &&
                (op.rect.bottom - box.rect.bottom).abs() <= 1.5)
              op,
        ];
        expect(rings, isNotEmpty, reason: 'the box has its line2 ring');

        expect(rig.text(tester), _fenced);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'the code box takes no press and a hit on a code line reaches the field',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _fenced);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final glyph = wi305GlyphRect(tester, rig, _at(_fenced, 'let y') + 2);
        final boxes = [
          for (final op in _codeFills(wi306Paint(tester)))
            if (wi306Covers(op.rect, glyph)) op.rect,
        ];
        expect(boxes, hasLength(1), reason: 'the code box is drawn');
        final box = boxes.single.intersect(field);
        for (final point in [
          glyph.center,
          Offset(box.left + 2, glyph.center.dy),
          Offset(box.right - 2, glyph.center.dy),
          Offset(box.center.dx, box.top + 2),
          Offset(box.center.dx, box.bottom - 2),
        ]) {
          expect(
            wi306HitsField(tester, rig, point),
            isTrue,
            reason: 'a press at $point on a code row reaches the field',
          );
        }
      },
      variant: _ios,
    );

    testWidgets('the code box reaches 12 px past the text on each side', (
      tester,
    ) async {
      final rig = await pumpLivePreview(tester, person: _fenced);
      await rig.unfocus(tester);
      final field = wi306EditableRect(tester, rig);
      final glyph = wi305GlyphRect(tester, rig, _at(_fenced, 'let y') + 2);
      final boxes = [
        for (final op in _codeFills(wi306Paint(tester)))
          if (wi306Covers(op.rect, glyph)) op.rect,
      ];
      expect(boxes, hasLength(1), reason: 'the code box is drawn');
      expect(
        boxes.single.left,
        closeTo(field.left - 12, 1),
        reason: 'the box starts 12 px left of the text',
      );
      expect(
        boxes.single.right,
        closeTo(field.right + 12, 1),
        reason: 'the box ends 12 px right of the text',
      );
    }, variant: _ios);

    testWidgets(
      'a code block closed on the last line without a line break keeps its bottom padding',
      (tester) async {
        const person =
            'Top words here\n'
            'Before the code\n'
            '```\n'
            'let x = 1;\n'
            'let y = 2;\n'
            '```';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final last = wi305GlyphRect(tester, rig, _at(person, 'let y'));
        final boxes = [
          for (final op in _codeFills(wi306Paint(tester)))
            if (wi306Covers(op.rect, last)) op.rect,
        ];
        expect(boxes, hasLength(1), reason: 'the code box is drawn');
        expect(
          boxes.single.bottom,
          greaterThanOrEqualTo(last.bottom + 8),
          reason: 'the box keeps its bottom padding below the last code line',
        );
        expect(
          boxes.single.bottom,
          lessThanOrEqualTo(last.bottom + 20),
          reason: 'and no more than a padding and a line below it',
        );
      },
      variant: _ios,
    );
  });

  group('AC2 fence lines reveal from any line of the block', () {
    testWidgets(
      'with the caret or a selection on any line of a fenced code block both fence lines show in fg2',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: _fenced);
        final open = _at(_fenced, '```dart');
        final inside = _at(_fenced, 'let y');
        final close = _at(_fenced, '```\n', from: open + 3);
        final after = _at(_fenced, 'After');

        void expectRevealed(String where) {
          _expectShown(tester, rig, open, open + 7, 'opening fence, $where');
          _expectShown(tester, rig, close, close + 3, 'closing fence, $where');
          _expectFg2(rig, tester, open, open + 7);
          _expectFg2(rig, tester, close, close + 3);
        }

        void expectHiddenFences(String where) {
          _expectHidden(tester, rig, open, open + 7, 'opening fence, $where');
          _expectHidden(tester, rig, close, close + 3, 'closing fence, $where');
        }

        await rig.focusAt(tester, after + 2);
        expectHiddenFences('caret below the block');

        for (final (where, caret) in [
          ('caret at the opening fence start', open),
          ('caret at the opening fence end', open + 7),
          ('caret inside a code line', inside + 3),
          ('caret at the closing fence start', close),
          ('caret at the closing fence end', close + 3),
        ]) {
          await rig.caret(tester, caret);
          expectRevealed(where);
        }

        // A range selection inside one code line, and one from the line
        // above that ends on the opening fence.
        await rig.select(
          tester,
          TextSelection(baseOffset: inside, extentOffset: inside + 3),
        );
        expectRevealed('selection inside a code line');
        final before = _at(_fenced, 'Before');
        await rig.select(
          tester,
          TextSelection(baseOffset: before + 2, extentOffset: open),
        );
        expectRevealed('selection ending at the opening fence');

        await rig.caret(tester, after + 2);
        expectHiddenFences('caret back below the block');
        await rig.caret(tester, before + 2);
        expectHiddenFences('caret above the block');

        // Without focus nothing reveals, whatever the caret.
        await rig.caret(tester, inside + 3);
        expectRevealed('caret back inside');
        await rig.unfocus(tester);
        expectHiddenFences('no focus');

        expect(rig.text(tester), _fenced);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC3 rule lines', () {
    testWidgets(
      'a rule line draws a rule with its characters hidden and shows them while the caret is on the line',
      (tester) async {
        const person =
            'Top words here\n'
            'Above the rule\n'
            '---\n'
            'Between rules\n'
            '___\n'
            'Below the rule\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final dash = _at(person, '---');
        final under = _at(person, '___');

        List<Wi306Op> rulesBetween(String above, String below) {
          final top = wi305GlyphRect(tester, rig, _at(person, above));
          final bottom = wi305GlyphRect(tester, rig, _at(person, below));
          return [
            for (final op in _rules(wi306Paint(tester), field.width * 0.8))
              if (op.rect.center.dy >= top.bottom - wi306Eps &&
                  op.rect.center.dy <= bottom.top + wi306Eps)
                op,
          ];
        }

        void expectNoRule(String above, String below, String what) {
          expect(
            rulesBetween(above, below),
            isEmpty,
            reason: 'no rule is drawn through the revealed $what',
          );
        }

        void expectRule(int at, String above, String below, String what) {
          final rules = rulesBetween(above, below);
          expect(rules, hasLength(1), reason: 'one rule drawn for $what');
          final rule = rules.single;
          expect(
            rule.rect.left,
            closeTo(field.left, 2),
            reason: '$what starts at the field text left',
          );
          expect(
            rule.rect.right,
            closeTo(field.right, 4),
            reason: '$what spans the field width',
          );
        }

        _expectHidden(tester, rig, dash, dash + 3, 'the --- characters');
        _expectHidden(tester, rig, under, under + 3, 'the ___ characters');
        expectRule(dash, 'Above', 'Between', 'the --- line');
        expectRule(under, 'Between', 'Below', 'the ___ line');

        // The caret on the line shows its characters, in fg2.
        await rig.focusAt(tester, dash + 1);
        _expectShown(tester, rig, dash, dash + 3, 'the --- characters');
        _expectFg2(rig, tester, dash, dash + 3);
        _expectHidden(tester, rig, under, under + 3, 'the other rule');
        // The rule is not drawn through the characters; the other stays.
        expectNoRule('Above', 'Between', 'the --- line');
        expectRule(under, 'Between', 'Below', 'the ___ line');

        await rig.caret(tester, under + 3);
        _expectShown(tester, rig, under, under + 3, 'the ___ characters');
        _expectHidden(tester, rig, dash, dash + 3, 'the --- characters again');
        expectNoRule('Between', 'Below', 'the ___ line');
        expectRule(dash, 'Above', 'Between', 'the --- line again');

        // Off the line, hidden again, both rules back.
        await rig.caret(tester, _at(person, 'Below') + 2);
        _expectHidden(tester, rig, dash, dash + 3, 'the --- characters');
        _expectHidden(tester, rig, under, under + 3, 'the ___ characters');
        expectRule(dash, 'Above', 'Between', 'the --- line back');
        expectRule(under, 'Between', 'Below', 'the ___ line back');

        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a rule on the last line without a line break is drawn on its row',
      (tester) async {
        const person = 'Top words here\nAbove the rule\n---';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final above = wi305GlyphRect(tester, rig, _at(person, 'Above'));
        final rules = _rules(wi306Paint(tester), field.width * 0.8);
        expect(rules, hasLength(1), reason: 'the rule is drawn');
        final y = rules.single.rect.center.dy;
        expect(
          y,
          greaterThanOrEqualTo(above.bottom + 4),
          reason: 'the rule is in its own row, not on the line above',
        );
        expect(
          y,
          lessThanOrEqualTo(above.bottom + 11),
          reason: 'about the middle of a body line below it',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the drawn rule takes no press and a hit on it reaches the field',
      (tester) async {
        const person =
            'Top words here\n'
            'Above the rule\n'
            '---\n'
            'Below the rule\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final top = wi305GlyphRect(tester, rig, _at(person, 'Above'));
        final bottom = wi305GlyphRect(tester, rig, _at(person, 'Below'));
        final rules = [
          for (final op in _rules(wi306Paint(tester), field.width * 0.8))
            if (op.rect.center.dy >= top.bottom - wi306Eps &&
                op.rect.center.dy <= bottom.top + wi306Eps)
              op,
        ];
        expect(rules, hasLength(1), reason: 'the rule is drawn');
        final y = rules.single.rect.center.dy;
        for (final x in [field.left + 2, field.center.dx, field.right - 2]) {
          expect(
            wi306HitsField(tester, rig, Offset(x, y)),
            isTrue,
            reason: 'a press on the rule at $x reaches the field',
          );
        }
      },
      variant: _ios,
    );
  });

  group('AC10 non-image Attachment lines', () {
    testWidgets(
      'a non image attachment line shows its name as link text and no file row',
      (tester) async {
        final line = '[report.pdf](${wi306Path('report.pdf')})';
        final person = 'Top words here\n$line\nAfter words\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final start = _at(person, line);
        final name = start + 1;
        final link = MobileMarkdownStyles.span(ReadSpanKind.link)!;

        _expectHidden(tester, rig, start, start + 1, 'the [');
        _expectHidden(
          tester,
          rig,
          name + 'report.pdf'.length,
          start + line.length,
          'the ](path)',
        );
        _expectShown(tester, rig, name, name + 10, 'the name');
        for (var i = name; i < name + 'report.pdf'.length; i++) {
          final s = rig.drawnStyleAt(tester, i);
          expect(s.color, link.color, reason: 'link colour at $i');
          expect(s.decoration, link.decoration, reason: 'underlined at $i');
        }
        expect(find.byType(ReadFileRow), findsNothing, reason: 'no file row');
        expect(wi306AnyBlock(), findsNothing, reason: 'no image block');
      },
      variant: _ios,
    );
  });

  group('AC11 transclusion lines', () {
    testWidgets(
      'a transclusion line shows the excerpt glyph and the title in the wikilink style with its markup hidden and its raw line while the caret touches it',
      (tester) async {
        const resolved = '![[2026-11-29#^q1w2e3]]';
        const unresolved = '![[2026-10-01#^zz9yy8]]';
        const person =
            'Top words here\n'
            'Above the excerpt\n'
            'Second plain line\n'
            '$resolved\n'
            'Between excerpts\n'
            '$unresolved\n'
            'Below the excerpt\n';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          titles: const {'01M6306EXCERPT0000000000A1': '2026-11-29'},
        );
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        // Measured between two plain lines below the first (line 0's glyph
        // box has no leading above it, so its pitch reads shorter).
        final pitch = wi306Pitch(tester, rig, 1);

        for (final (line, raw, color, underline) in [
          (3, resolved, OmColors.accent, false),
          (5, unresolved, OmColors.fg2, true),
        ]) {
          final start = _at(person, raw);
          final title = start + 3;
          final hash = start + raw.indexOf('#^');
          final end = start + raw.length;
          // The `[` right before the title is hidden but carries the glyph's
          // room through its letter spacing (Spec #299 Technical Decisions);
          // the `![` before it takes no width.
          _expectHidden(tester, rig, start, title - 1, 'the ![ of line $line');
          expect(
            rig.widthOf(tester, title - 1, title),
            greaterThan(16),
            reason: 'the [ before the title of line $line holds the glyph room',
          );
          _expectHidden(tester, rig, hash, end, 'the #^id and ]] of $line');
          _expectShown(tester, rig, title, hash, 'the title of line $line');
          for (var i = title; i < hash; i++) {
            final s = rig.drawnStyleAt(tester, i);
            expect(s.color, color, reason: 'wikilink colour at $i');
            expect(
              s.decoration == TextDecoration.underline,
              underline,
              reason: 'wikilink underline at $i',
            );
          }

          // One line: no excerpt content under it.
          expect(
            wi306LineHeight(tester, rig, line, pitch),
            closeTo(pitch, wi306Eps),
            reason: 'transclusion line $line takes one body line',
          );

          // The excerpt glyph: drawn on the title's row, left of the
          // title, inside the field.
          final titleGlyph = wi305GlyphRect(tester, rig, title);
          expect(
            titleGlyph.left,
            greaterThan(field.left + 8),
            reason: 'the title leaves room for the glyph on line $line',
          );
          final ops = wi306Paint(tester);
          final paragraph = wi306FieldParagraph(ops, titleGlyph);
          final glyphs = _drawnLeftOf(
            ops,
            paragraph,
            titleGlyph,
            left: field.left,
            right: titleGlyph.left,
          );
          expect(
            glyphs,
            isNotEmpty,
            reason: 'an excerpt glyph is drawn before the title of $line',
          );
        }
        expect(find.text("Couldn't load this excerpt"), findsNothing);

        // The caret touching the line shows its raw line (markup in fg2)
        // and no glyph.
        final start = _at(person, resolved);
        final end = start + resolved.length;
        await rig.focusAt(tester, end);
        _expectShown(tester, rig, start, start + 3, 'the ![[ revealed');
        _expectShown(
          tester,
          rig,
          start + resolved.indexOf('#^'),
          end,
          'the #^id and ]] revealed',
        );
        _expectFg2(rig, tester, start, start + 3);
        final titleGlyph = wi305GlyphRect(tester, rig, start + 3);
        final ops = wi306Paint(tester);
        final markGlyph = wi305GlyphRect(tester, rig, start);
        final paragraph = wi306FieldParagraph(ops, titleGlyph);
        expect(
          _drawnLeftOf(
            ops,
            paragraph,
            titleGlyph,
            left: field.left,
            right: markGlyph.left,
          ),
          isEmpty,
          reason: 'no glyph before the revealed raw line',
        );
        // The other line stays hidden.
        final other = _at(person, unresolved);
        _expectHidden(tester, rig, other, other + 2, 'the other ![');

        // At the line start too, and off the line it hides again.
        await rig.caret(tester, start);
        _expectShown(tester, rig, start, start + 3, 'the ![[ at line start');
        await rig.caret(tester, _at(person, 'Below') + 2);
        _expectHidden(tester, rig, start, start + 2, 'the ![ off the line');

        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a transclusion line at 200 percent text leaves room for the scaled excerpt glyph before its title',
      (tester) async {
        const raw = '![[2026-11-29#^q1w2e3]]';
        const person =
            'Top words here\nAbove the excerpt\nSecond line\n$raw\nBelow\n';
        final rig = await pumpLivePreview(tester, person: person, textScale: 2);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final title = _at(person, raw) + 3;
        final titleGlyph = wi305GlyphRect(tester, rig, title);
        final ops = wi306Paint(tester);
        final glyphs = _drawnLeftOf(
          ops,
          wi306FieldParagraph(ops, titleGlyph),
          titleGlyph,
          left: field.left,
          right: titleGlyph.left,
        );
        expect(glyphs, isNotEmpty, reason: 'the excerpt glyph is drawn');
        final width = glyphs.map((g) => g.rect.width).reduce(math.max);
        final right = glyphs.map((g) => g.rect.right).reduce(math.max);
        // The 16 point glyph is 32 at 200 percent, and its room is the
        // glyph and its 6 point gap.
        expect(width, closeTo(32, 3), reason: 'the glyph is scaled to 200%');
        expect(
          right,
          lessThanOrEqualTo(titleGlyph.left + wi306Eps),
          reason: 'the glyph ends before the title',
        );
        expect(
          titleGlyph.left - field.left,
          closeTo(32 + 6, 3),
          reason: 'the title starts after the scaled glyph and its gap',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the excerpt glyph takes no press and a hit on it reaches the field',
      (tester) async {
        const raw = '![[2026-11-29#^q1w2e3]]';
        const person = 'Top words here\nAbove the excerpt\n$raw\nBelow\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final field = wi306EditableRect(tester, rig);
        final title = wi305GlyphRect(tester, rig, _at(person, raw) + 3);
        final ops = wi306Paint(tester);
        final glyphs = _drawnLeftOf(
          ops,
          wi306FieldParagraph(ops, title),
          title,
          left: field.left,
          right: title.left,
        );
        expect(glyphs, isNotEmpty, reason: 'the excerpt glyph is drawn');
        for (final g in glyphs) {
          expect(
            wi306HitsField(tester, rig, g.rect.center),
            isTrue,
            reason:
                'a press on the glyph at ${g.rect.center} reaches the field',
          );
        }
      },
      variant: _ios,
    );
  });
}
