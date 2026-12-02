// WI #304 (Spec #299 Reqs 1-5, 7, 9, 10, 18; rulings D6, D7, D11, D17): the
// mobile editor field draws its markdown rendered in place through
// LivePreviewController. Every test pumps the real editor on Today through
// the live-preview rig and reads what the field draws: the RenderEditable's
// span (styles) and its laid-out boxes (hidden markup is zero width, its
// characters kept).
//
// Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/editor/web_link_dialog.dart'
    show mobileWebLinkAddKey, mobileWebLinkDialogKey, mobileWebLinkUrlFieldKey;
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/mobile/read/read_blocks.dart'
    show ReadSpanKind;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// A valid Attachment hash (64 lowercase hex characters starting `ab`).
final String _hash = 'ab${'c' * 62}';

/// The Attachment path of [name].
String _obj(String name) => 'objects/ab/$_hash/$name';

/// Below this a drawn range counts as zero width.
const _zero = 0.5;

/// The note-titles list of the tests that resolve wikilinks.
const _titles = {'01M6304GARDEN00000000000A1': 'Garden plan'};

/// The offset of the first [needle] in [text] at or after [from].
int _at(String text, String needle, {int from = 0}) {
  final i = text.indexOf(needle, from);
  expect(i, isNonNegative, reason: '"$needle" is in the text');
  return i;
}

/// The drawn width of one plain body glyph (the first code unit of
/// [plain] in the field).
double _unit(WidgetTester tester, LivePreviewRig rig, String plain) =>
    rig.widthOfText(tester, plain.substring(0, 1));

/// #305 replaced #304's interim raw fg2 quote marker: the marker is laid out
/// as the bar plus its inset and drawn transparent under the quote bar.
void _expectQuoteMarkerHidden(WidgetTester tester, LivePreviewRig rig) {
  expect(
    rig.widthOf(tester, 0, 2),
    closeTo(
      MobileMarkdownStyles.quoteBarWidth + MobileMarkdownStyles.quoteInset,
      0.5,
    ),
    reason: 'the quote marker takes the bar and its inset',
  );
  expect(
    rig.drawnStyleAt(tester, 1).color?.a,
    0,
    reason: 'the quote marker is not drawn as text',
  );
}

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
  String what, {
  required double unit,
}) {
  expect(
    rig.widthOf(tester, start, end),
    greaterThan(unit * (end - start) * 0.9),
    reason: '$what is drawn at its normal width',
  );
}

/// Puts the caret at [caret] inside a token whose markup `[hiddenStart,
/// hiddenEnd)` then shows (checked), takes the focus away and checks the
/// field keeps that caret: Flutter keeps a field's selection when it loses
/// focus, so only the controller's focus flag hides the markup again.
Future<void> _unfocusedWithCaretIn(
  WidgetTester tester,
  LivePreviewRig rig, {
  required int caret,
  required int hiddenStart,
  required int hiddenEnd,
  required String what,
}) async {
  await rig.focusAt(tester, caret);
  expect(rig.focused(tester), isTrue, reason: 'focused for $what');
  expect(
    rig.widthOf(tester, hiddenStart, hiddenEnd),
    greaterThan(_zero),
    reason: '$what shows while the caret is in its token',
  );
  await rig.unfocus(tester);
  expect(rig.focused(tester), isFalse, reason: 'unfocused for $what');
  expect(
    rig.editor.fieldSelection(tester),
    TextSelection.collapsed(offset: caret),
    reason: 'the unfocused field keeps its caret for $what',
  );
}

/// Whether [style] is underlined.
bool _underlined(TextStyle style) =>
    style.decoration?.contains(TextDecoration.underline) ?? false;

/// Whether [span] and every span under it is a TextSpan.
bool _onlyTextSpans(InlineSpan span) {
  var only = true;
  span.visitChildren((s) {
    if (s is! TextSpan) only = false;
    return true;
  });
  return only;
}

/// A note holding every construct of Spec Req 4 and Req 5, list items and
/// quotes included.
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

void main() {
  holdFontFetches();

  group('AC1 the field uses LivePreviewController', () {
    testWidgets(
      'the editor field uses the live preview controller and draws only TextSpans with its exact text',
      (tester) async {
        final rig = await pumpLivePreview(
          tester,
          person: _everyConstruct,
          titles: _titles,
        );
        rig.controller(tester);
        final heading = _at(_everyConstruct, 'Heading one');
        for (final focused in [true, false]) {
          if (!focused) await rig.unfocus(tester);
          final span = rig.drawnSpan(tester);
          expect(_onlyTextSpans(span), isTrue, reason: 'focused $focused');
          expect(
            span.toPlainText(),
            _everyConstruct,
            reason: 'code unit for code unit, focused $focused',
          );
          expect(
            rig.drawnStyleAt(tester, heading).fontSize,
            rig.styles(tester).heading(1).fontSize,
            reason: 'the note is rendered, focused $focused',
          );
        }
      },
      variant: _ios,
    );
  });

  group('AC2 headings without focus', () {
    testWidgets(
      'without focus each heading level draws in the read view heading style with its hashes and space at zero width',
      (tester) async {
        final person = [
          for (var level = 1; level <= 6; level++) ...[
            '${'#' * level} Level $level title',
            'Body under $level',
          ],
          '',
        ].join('\n');
        final rig = await pumpLivePreview(tester, person: person);
        final styles = rig.styles(tester);
        for (var level = 1; level <= 6; level++) {
          final line = _at(person, '${'#' * level} Level $level');
          final text = line + level + 1;
          await _unfocusedWithCaretIn(
            tester,
            rig,
            caret: text + 2,
            hiddenStart: line,
            hiddenEnd: text,
            what: 'the h$level hashes',
          );
          final expected = styles.heading(level);
          final drawn = rig.drawnStyleAt(tester, text);
          expect(drawn.fontSize, expected.fontSize, reason: 'h$level size');
          expect(drawn.fontWeight, expected.fontWeight, reason: 'h$level');
          expect(drawn.height, expected.height, reason: 'h$level height');
          expect(drawn.fontFamily, expected.fontFamily, reason: 'h$level');
          _expectHidden(tester, rig, line, text, 'the h$level hashes');
          final body = _at(person, 'Body under $level');
          expect(
            rig.drawnStyleAt(tester, body).fontSize,
            styles.body.fontSize,
            reason: 'the line under h$level is body text',
          );
        }
      },
      variant: _ios,
    );
  });

  group('AC3 emphasis and code without focus', () {
    testWidgets(
      'without focus bold italic bold italic strike and code spans draw in the read view styles with zero width delimiters',
      (tester) async {
        const person =
            'Mix **bold** then _ital_ then ***both*** then ~~gone~~ '
            'then `code` end\n';
        final rig = await pumpLivePreview(tester, person: person);
        final unit = _unit(tester, rig, 'M');

        // (markup, content, read view span kind)
        for (final (open, content, close, kind) in [
          ('**', 'bold', '**', ReadSpanKind.bold),
          ('_', 'ital', '_', ReadSpanKind.italic),
          ('***', 'both', '***', ReadSpanKind.boldItalic),
          ('~~', 'gone', '~~', ReadSpanKind.strike),
          ('`', 'code', '`', ReadSpanKind.code),
        ]) {
          final start = _at(person, '$open$content$close');
          final text = start + open.length;
          final end = text + content.length;
          await _unfocusedWithCaretIn(
            tester,
            rig,
            caret: text + 1,
            hiddenStart: start,
            hiddenEnd: text,
            what: 'the opening $open',
          );
          final expected = MobileMarkdownStyles.span(kind)!;
          final drawn = rig.drawnStyleAt(tester, text);
          if (expected.fontWeight != null) {
            expect(drawn.fontWeight, expected.fontWeight, reason: content);
          }
          if (expected.fontStyle != null) {
            expect(drawn.fontStyle, expected.fontStyle, reason: content);
          }
          if (expected.decoration != null) {
            expect(
              drawn.decoration?.contains(expected.decoration!),
              isTrue,
              reason: content,
            );
          }
          if (kind == ReadSpanKind.code) {
            expect(drawn.fontFamily, expected.fontFamily, reason: 'mono');
            expect(drawn.fontSize, expected.fontSize, reason: 'code size');
            expect(drawn.color, expected.color, reason: 'code colour');
            expect(drawn.backgroundColor, expected.backgroundColor);
          }
          _expectHidden(tester, rig, start, text, 'the opening $open');
          _expectHidden(tester, rig, end, end + close.length, 'closing $close');
          _expectShown(tester, rig, text, end, content, unit: unit * 0.5);
        }
        expect(
          rig.drawnStyleAt(tester, _at(person, 'then')).fontWeight,
          isNot(FontWeight.w700),
          reason: 'plain words stay plain',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a quote line draws its tokens in the read view styles with the markup hidden without focus and shown in fg2 with the caret in the token',
      (tester) async {
        const person = '> quote with ~~gone~~ and **loud** end\nPlain words\n';
        final rig = await pumpLivePreview(tester, person: person);
        final unit = _unit(tester, rig, 'q');
        final strike = _at(person, '~~gone~~');
        final strikeText = strike + 2;
        final strikeEnd = strikeText + 'gone'.length;
        final bold = _at(person, '**loud**');
        final boldText = bold + 2;
        final boldEnd = boldText + 'loud'.length;

        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: strikeText + 1,
          hiddenStart: strike,
          hiddenEnd: strikeText,
          what: 'the strike markup on a quote line',
        );
        expect(
          rig
              .drawnStyleAt(tester, strikeText)
              .decoration
              ?.contains(TextDecoration.lineThrough),
          isTrue,
          reason: 'gone is struck through',
        );
        expect(
          rig.drawnStyleAt(tester, boldText).fontWeight,
          MobileMarkdownStyles.span(ReadSpanKind.bold)!.fontWeight,
          reason: 'loud is bold',
        );
        _expectHidden(tester, rig, strike, strikeText, 'the opening ~~');
        _expectHidden(tester, rig, strikeEnd, strikeEnd + 2, 'closing ~~');
        _expectHidden(tester, rig, bold, boldText, 'the opening **');
        _expectHidden(tester, rig, boldEnd, boldEnd + 2, 'the closing **');
        _expectQuoteMarkerHidden(tester, rig);

        await rig.focusAt(tester, strikeText + 1);
        _expectShown(tester, rig, strike, strikeText, 'the ~~', unit: unit);
        _expectShown(tester, rig, strikeEnd, strikeEnd + 2, '~~', unit: unit);
        expect(rig.drawnStyleAt(tester, strike).color, OmColors.fg2);
        expect(rig.drawnStyleAt(tester, strikeEnd).color, OmColors.fg2);
        _expectHidden(tester, rig, bold, boldText, 'the other token stays');
        _expectQuoteMarkerHidden(tester, rig);
      },
      variant: _ios,
    );
  });

  group('AC4 links tags and bare URLs without focus', () {
    testWidgets(
      'without focus a markdown link draws its text in the external link style with its brackets and url at zero width',
      (tester) async {
        const person = 'Read [the guide](https://example.org/guide) today\n';
        final rig = await pumpLivePreview(tester, person: person);
        final link = MobileMarkdownStyles.span(ReadSpanKind.link)!;
        final open = _at(person, '[the guide]');
        final text = open + 1;
        final close = _at(person, '](https');
        final end = _at(person, ') today') + 1;
        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: text + 4,
          hiddenStart: close,
          hiddenEnd: end,
          what: 'the ](url)',
        );

        final drawn = rig.drawnStyleAt(tester, text);
        expect(drawn.color, link.color, reason: 'info');
        expect(_underlined(drawn), isTrue);
        _expectHidden(tester, rig, open, text, 'the [');
        _expectHidden(tester, rig, close, end, 'the ](url)');
        _expectShown(
          tester,
          rig,
          text,
          close,
          'the link text',
          unit: _unit(tester, rig, 'R') * 0.5,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'without focus a bare URL draws in the link style and a tag in the tag style with its hash shown',
      (tester) async {
        const person = 'Visit https://example.org/x and #garden soon\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final unit = _unit(tester, rig, 'V');

        final url = _at(person, 'https://');
        final urlEnd = url + 'https://example.org/x'.length;
        final link = MobileMarkdownStyles.span(ReadSpanKind.link)!;
        final drawnUrl = rig.drawnStyleAt(tester, url);
        expect(drawnUrl.color, link.color);
        expect(_underlined(drawnUrl), isTrue);
        _expectShown(tester, rig, url, urlEnd, 'the bare URL', unit: unit);

        final tag = _at(person, '#garden');
        final tagStyle = MobileMarkdownStyles.span(ReadSpanKind.tag)!;
        expect(rig.drawnStyleAt(tester, tag).color, tagStyle.color);
        expect(rig.drawnStyleAt(tester, tag + 1).color, tagStyle.color);
        _expectShown(tester, rig, tag, tag + 1, 'the tag hash', unit: unit);
        expect(
          rig.drawnStyleAt(tester, _at(person, 'soon')).color,
          OmColors.fg0,
        );
      },
      variant: _ios,
    );
  });

  group('AC5 wikilinks without focus', () {
    testWidgets(
      'without focus a resolved wikilink draws its alias or title in accent and an unresolved one in fg2 underlined with its markup at zero width',
      (tester) async {
        const person =
            'See [[Garden plan]] and [[Garden plan~about|the plan]] '
            'and [[Garden plan~about]] and [[Missing note]] now\n';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          titles: _titles,
        );
        final unit = _unit(tester, rig, 'S') * 0.5;

        // Resolved, title shown.
        final plain = _at(person, '[[Garden plan]]');
        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: plain + 5,
          hiddenStart: plain,
          hiddenEnd: plain + 2,
          what: 'the [[ of a resolved title',
        );
        var drawn = rig.drawnStyleAt(tester, plain + 2);
        expect(drawn.color, OmColors.accent, reason: 'resolved title');
        expect(_underlined(drawn), isFalse, reason: 'resolved');
        _expectHidden(tester, rig, plain, plain + 2, 'the [[');
        _expectHidden(tester, rig, plain + 13, plain + 15, 'the ]]');
        _expectShown(tester, rig, plain + 2, plain + 13, 'title', unit: unit);

        // Resolved, alias shown; title, kind and pipe hidden.
        final alias = _at(person, '[[Garden plan~about|the plan]]');
        final aliasText = _at(person, 'the plan');
        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: aliasText + 2,
          hiddenStart: alias,
          hiddenEnd: aliasText,
          what: 'the markup before an alias',
        );
        drawn = rig.drawnStyleAt(tester, aliasText);
        expect(drawn.color, OmColors.accent, reason: 'resolved alias');
        _expectHidden(tester, rig, alias, aliasText, '[[Garden plan~about|');
        _expectHidden(tester, rig, aliasText + 8, aliasText + 10, 'the ]]');
        _expectShown(
          tester,
          rig,
          aliasText,
          aliasText + 8,
          'alias',
          unit: unit,
        );

        // Resolved with a kind and no alias: the kind hidden.
        final kind = _at(person, '[[Garden plan~about]]');
        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: kind + 5,
          hiddenStart: kind + 13,
          hiddenEnd: kind + 21,
          what: 'the ~about]]',
        );
        _expectHidden(tester, rig, kind, kind + 2, 'the [[');
        _expectHidden(tester, rig, kind + 13, kind + 21, 'the ~about]]');
        expect(rig.drawnStyleAt(tester, kind + 2).color, OmColors.accent);

        // Unresolved.
        final missing = _at(person, '[[Missing note]]');
        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: missing + 5,
          hiddenStart: missing,
          hiddenEnd: missing + 2,
          what: 'the [[ of an unresolved title',
        );
        drawn = rig.drawnStyleAt(tester, missing + 2);
        expect(drawn.color, OmColors.fg2, reason: 'unresolved');
        expect(_underlined(drawn), isTrue, reason: 'unresolved underline');
        _expectHidden(tester, rig, missing, missing + 2, 'the [[');
        _expectHidden(tester, rig, missing + 14, missing + 16, 'the ]]');
      },
      variant: _ios,
    );
  });

  group('AC6 attachments without focus', () {
    testWidgets(
      'an inline attachment reference and a non image attachment line draw their text in the link style with the markdown at zero width',
      (tester) async {
        final person = [
          'See [report.pdf](${_obj('report.pdf')}) and '
              '![scan.png](${_obj('scan.png')}) here',
          '[notes.txt](${_obj('notes.txt')})',
          '',
        ].join('\n');
        final rig = await pumpLivePreview(tester, person: person);
        final link = MobileMarkdownStyles.span(ReadSpanKind.link)!;
        final unit = _unit(tester, rig, 'S') * 0.5;

        for (final (open, name) in [
          ('[', 'report.pdf'),
          ('![', 'scan.png'),
          ('[', 'notes.txt'),
        ]) {
          final start = _at(person, '$open$name](');
          final text = start + open.length;
          final close = text + name.length;
          final end = _at(person, ')', from: close) + 1;
          await _unfocusedWithCaretIn(
            tester,
            rig,
            caret: text + 2,
            hiddenStart: close,
            hiddenEnd: end,
            what: 'the path of $name',
          );
          final drawn = rig.drawnStyleAt(tester, text);
          expect(drawn.color, link.color, reason: name);
          expect(_underlined(drawn), isTrue, reason: name);
          _expectHidden(tester, rig, start, text, 'the $open of $name');
          _expectHidden(tester, rig, close, end, 'the path of $name');
          _expectShown(tester, rig, text, close, name, unit: unit);
        }
      },
      variant: _ios,
    );
  });

  group('AC7 tables', () {
    testWidgets(
      'table lines draw in the body font with bold header cells and fg2 pipes and delimiter line and nothing hides with the caret inside',
      (tester) async {
        const table =
            '| Day | Task |\n'
            '| --- | --- |\n'
            '| Mon | **Bake** [[Garden plan]] |\n';
        const person = 'Intro\n$table';
        final rig = await pumpLivePreview(
          tester,
          person: person,
          titles: _titles,
        );
        final styles = rig.styles(tester);
        final unit = _unit(tester, rig, 'I') * 0.5;
        final tableStart = _at(person, '| Day');

        Future<void> expectTable(String when) async {
          for (final cell in ['Day', 'Task']) {
            final s = rig.drawnStyleAt(tester, _at(person, cell));
            expect(s.fontWeight, FontWeight.w700, reason: '$cell $when');
            expect(s.fontFamily, styles.body.fontFamily, reason: when);
            expect(s.fontSize, styles.body.fontSize, reason: when);
          }
          final mon = rig.drawnStyleAt(tester, _at(person, 'Mon'));
          expect(mon.fontFamily, styles.body.fontFamily, reason: when);
          expect(mon.fontWeight, isNot(FontWeight.w700), reason: when);
          for (var i = tableStart; i < person.length; i++) {
            final c = person[i];
            if (c == '\n') continue;
            if (c == '|') {
              expect(
                rig.drawnStyleAt(tester, i).color,
                OmColors.fg2,
                reason: 'the pipe at $i $when',
              );
            }
            _expectShown(tester, rig, i, i + 1, '"$c" at $i $when', unit: unit);
          }
          // A cell's token markup stays plain: only the pipes and the
          // delimiter line are fg2, even where the caret reveals a token.
          final plain = rig.drawnStyleAt(tester, _at(person, 'Mon')).color;
          expect(plain, isNot(OmColors.fg2), reason: 'body text colour');
          for (final markup in ['**Bake**', '[[Garden plan]]']) {
            final at = _at(person, markup);
            for (var i = at; i < at + markup.length; i++) {
              if (person[i] == ' ') continue;
              expect(
                rig.drawnStyleAt(tester, i).color,
                plain,
                reason: 'the cell markup "${person[i]}" at $i $when',
              );
            }
          }
          final delimiter = _at(person, '| --- |');
          for (var i = delimiter; i < delimiter + '| --- | --- |'.length; i++) {
            expect(
              rig.drawnStyleAt(tester, i).color,
              OmColors.fg2,
              reason: 'the delimiter line at $i $when',
            );
          }
        }

        await _unfocusedWithCaretIn(
          tester,
          rig,
          caret: _at(person, 'Bake') + 1,
          hiddenStart: _at(person, '**Bake**'),
          hiddenEnd: _at(person, '**Bake**') + 2,
          what: 'the bold markup of the cell',
        );
        await expectTable('without focus');
        await rig.focusAt(tester, _at(person, 'Bake') + 1);
        await expectTable('with the caret in a bold cell');
        await rig.focusAt(tester, _at(person, 'Garden') + 1);
        await expectTable('with the caret in a wikilink cell');
      },
      variant: _ios,
    );
  });

  group('AC8 token and heading reveal with focus', () {
    testWidgets(
      'with focus the token the caret is in or touching draws its markup in fg2 at normal width and other tokens stay hidden',
      (tester) async {
        const person = 'Mix **one** and **two** here\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final unit = _unit(tester, rig, 'M');
        final one = _at(person, '**one**');
        final oneEnd = one + '**one**'.length;
        final two = _at(person, '**two**');

        for (final (caret, where) in [
          (one + 3, 'inside'),
          (one, 'at its start'),
          (oneEnd, 'at its end'),
        ]) {
          await rig.focusAt(tester, caret);
          _expectShown(
            tester,
            rig,
            one,
            one + 2,
            'the opening ** $where',
            unit: unit,
          );
          _expectShown(
            tester,
            rig,
            oneEnd - 2,
            oneEnd,
            'the closing ** $where',
            unit: unit,
          );
          expect(
            rig.drawnStyleAt(tester, one).color,
            OmColors.fg2,
            reason: 'revealed markup is fg2 ($where)',
          );
          expect(
            rig.drawnStyleAt(tester, oneEnd - 1).color,
            OmColors.fg2,
            reason: 'revealed markup is fg2 ($where)',
          );
          _expectHidden(tester, rig, two, two + 2, 'the other token ($where)');
        }

        for (final (caret, where) in [
          (one - 1, 'one before its start'),
          (oneEnd + 1, 'one after its end'),
        ]) {
          await rig.focusAt(tester, caret);
          _expectHidden(tester, rig, one, one + 2, 'the opening ** ($where)');
          _expectHidden(tester, rig, oneEnd - 2, oneEnd, 'closing ** ($where)');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'with focus a heading shows its hashes in fg2 while the caret is on its line',
      (tester) async {
        const person = '## Plans for **spring**\nBody words here\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final unit = _unit(tester, rig, 'B') * 0.5;
        final lineEnd = _at(person, '\n');
        final bold = _at(person, '**spring**');

        for (final (caret, where) in [
          (lineEnd, 'at the line end'),
          (_at(person, 'Plans') + 2, 'in the heading words'),
          (0, 'at the line start'),
        ]) {
          await rig.focusAt(tester, caret);
          _expectShown(
            tester,
            rig,
            0,
            3,
            'the ## and space $where',
            unit: unit,
          );
          expect(
            rig.drawnStyleAt(tester, 0).color,
            OmColors.fg2,
            reason: where,
          );
          if (caret < bold) {
            _expectHidden(tester, rig, bold, bold + 2, 'the bold ** ($where)');
          }
        }

        await rig.focusAt(tester, _at(person, 'words'));
        _expectHidden(
          tester,
          rig,
          0,
          3,
          'the ## with the caret on the body line',
        );
      },
      variant: _ios,
    );
  });

  group('AC10 range selections', () {
    testWidgets(
      'a range selection that overlaps or touches tokens reveals them and leaves the others hidden',
      (tester) async {
        const person = 'A **one** b **two** c **three** d\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final unit = _unit(tester, rig, 'A');
        final one = _at(person, '**one**');
        final two = _at(person, '**two**');
        final three = _at(person, '**three**');

        // From inside **one** to the start of **two** (touching it).
        await rig.focusAt(tester, one + 3);
        await rig.select(
          tester,
          TextSelection(baseOffset: one + 3, extentOffset: two),
        );
        _expectShown(
          tester,
          rig,
          one,
          one + 2,
          'the overlapped token',
          unit: unit,
        );
        _expectShown(
          tester,
          rig,
          two,
          two + 2,
          'the touched token',
          unit: unit,
        );
        _expectHidden(tester, rig, three, three + 2, 'the untouched token');

        // Backwards, from the end of **three** into the b of the text.
        final threeEnd = three + '**three**'.length;
        await rig.select(
          tester,
          TextSelection(baseOffset: threeEnd, extentOffset: two + 7 + 1),
        );
        _expectShown(
          tester,
          rig,
          three,
          three + 2,
          'touched at its end',
          unit: unit,
        );
        _expectHidden(tester, rig, one, one + 2, 'the token outside');
        _expectHidden(tester, rig, two, two + 2, 'the token before the range');
      },
      variant: _ios,
    );
  });

  group('AC13 freeze and thaw', () {
    testWidgets(
      'after freezeReveal selection changes keep the revealed set and thawReveal applies the current selection without changing the text',
      (tester) async {
        const person = 'A **one** b **two** c\n';
        final rig = await pumpLivePreview(tester, person: person);
        final controller = rig.controller(tester);
        final unit = _unit(tester, rig, 'A');
        final one = _at(person, '**one**');
        final two = _at(person, '**two**');

        await rig.focusAt(tester, one + 3);
        _expectShown(
          tester,
          rig,
          one,
          one + 2,
          'one before the freeze',
          unit: unit,
        );

        controller.freezeReveal();
        await tester.pump();
        await rig.caret(tester, two + 3);
        _expectShown(tester, rig, one, one + 2, 'one while frozen', unit: unit);
        _expectHidden(tester, rig, two, two + 2, 'two while frozen');
        await rig.caret(tester, 0);
        _expectShown(tester, rig, one, one + 2, 'one still frozen', unit: unit);
        await rig.caret(tester, two + 3);
        final frozen = controller.value;

        controller.thawReveal();
        await tester.pump();
        expect(controller.value, frozen, reason: 'thaw changes no value');
        expect(rig.text(tester), person);
        _expectShown(
          tester,
          rig,
          two,
          two + 2,
          'two after the thaw',
          unit: unit,
        );
        _expectHidden(tester, rig, one, one + 2, 'one after the thaw');

        // After the thaw selection changes reveal again.
        await rig.caret(tester, one + 3);
        _expectShown(
          tester,
          rig,
          one,
          one + 2,
          'one after a later move',
          unit: unit,
        );
        _expectHidden(tester, rig, two, two + 2, 'two after a later move');
        expect(rig.contentChanges, isEmpty, reason: 'freeze and thaw');
      },
      variant: _ios,
    );
  });

  group('AC14 composing', () {
    testWidgets(
      'while the input method composes the live preview styling stays and the composing range is underlined',
      (tester) async {
        const person = 'Say **bold** then wordy here\n';
        final rig = await pumpLivePreview(tester, person: person);
        final bold = _at(person, '**bold**');
        final word = _at(person, 'wordy');
        await rig.focusAt(tester, word + 3);
        final controller = rig.editableWidget(tester).controller;
        controller.value = TextEditingValue(
          text: person,
          selection: TextSelection.collapsed(offset: word + 3),
          composing: TextRange(start: word, end: word + 5),
        );
        await tester.pump();

        expect(rig.drawnSpan(tester).toPlainText(), person);
        for (var i = word; i < word + 5; i++) {
          expect(
            _underlined(rig.drawnStyleAt(tester, i)),
            isTrue,
            reason: 'the composing range is underlined at $i',
          );
        }
        expect(
          _underlined(rig.drawnStyleAt(tester, _at(person, 'then'))),
          isFalse,
          reason: 'outside the composing range',
        );
        expect(
          rig.drawnStyleAt(tester, bold + 2).fontWeight,
          FontWeight.w700,
          reason: 'bold stays bold while composing',
        );
        _expectHidden(tester, rig, bold, bold + 2, 'the ** while composing');
      },
      variant: _ios,
    );
  });

  group('AC15 echo guards', () {
    testWidgets(
      'a sync refill draws the new text styled with no content change',
      (tester) async {
        const person = 'Before the refill\n';
        final rig = await pumpLivePreview(tester, person: person);
        rig.controller(tester);
        const refilled = '# Changed on the laptop\nwith **bold**\n';
        rig.editor.serveNote(
          wi261TodayNote,
          title: wi261Today,
          body: refilled,
          role: 'daily',
          version: 2,
        );
        rig.editor.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.editor.mobile.lifecycle.resume();
        await settleMobile(tester);
        await rig.unfocus(tester);

        expect(rig.text(tester), refilled, reason: 'the refill landed');
        expect(rig.drawnSpan(tester).toPlainText(), refilled);
        expect(
          rig.drawnStyleAt(tester, 2).fontSize,
          rig.styles(tester).heading(1).fontSize,
          reason: 'the new text is drawn rendered',
        );
        _expectHidden(tester, rig, 0, 2, 'the new heading hashes');
        expect(rig.contentChanges, isEmpty, reason: 'a refill is no edit');
        await rig.editor.advance(tester, _debounce * 4);
        expect(rig.editor.patches(wi261TodayNote), isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'one typed character makes exactly one content change and is drawn rendered',
      (tester) async {
        const person = '# Title\nSome **bold** words\n';
        final rig = await pumpLivePreview(tester, person: person);
        rig.controller(tester);
        await rig.attachKeyboard(tester);
        final at = _at(person, 'Title') + 5;
        await rig.typeAt(tester, at, 's');
        const typed = '# Titles\nSome **bold** words\n';

        expect(rig.text(tester), typed);
        expect(rig.contentChanges, hasLength(1), reason: 'one edit');
        expect(rig.drawnSpan(tester).toPlainText(), typed);
        expect(
          rig.drawnStyleAt(tester, 2).fontSize,
          rig.styles(tester).heading(1).fontSize,
        );
        final bold = _at(typed, '**bold**');
        _expectHidden(tester, rig, bold, bold + 2, 'the ** off the caret');
      },
      variant: _ios,
    );

    testWidgets('focus reveal and freeze thaw changes make no content change', (
      tester,
    ) async {
      const person = 'A **one** b **two** c\n';
      final rig = await pumpLivePreview(tester, person: person);
      final controller = rig.controller(tester);
      final one = _at(person, '**one**');
      final two = _at(person, '**two**');

      await rig.unfocus(tester);
      _expectHidden(tester, rig, one, one + 2, 'one without focus');
      await rig.focusAt(tester, one + 3);
      await rig.caret(tester, two + 3);
      controller.freezeReveal();
      await rig.caret(tester, one + 3);
      controller.thawReveal();
      await tester.pump();
      await rig.unfocus(tester);
      _expectHidden(tester, rig, two, two + 2, 'two without focus');

      expect(rig.text(tester), person);
      expect(rig.contentChanges, isEmpty);
      await rig.editor.advance(tester, _debounce * 4);
      expect(rig.editor.patches(wi261TodayNote), isEmpty);
    }, variant: _ios);
  });

  group('AC16 field props', () {
    testWidgets(
      'the field has no spell check configuration and keeps autocorrect and suggestions on with smart dashes and quotes off',
      (tester) async {
        final rig = await pumpLivePreview(tester, person: 'Plain words\n');
        final field = rig.editor.fieldWidget(tester);
        expect(field.spellCheckConfiguration, isNull);
        expect(field.autocorrect, isNot(isFalse));
        expect(field.enableSuggestions, isTrue);
        expect(field.smartDashesType, SmartDashesType.disabled);
        expect(field.smartQuotesType, SmartQuotesType.disabled);
        final editable = rig.editableWidget(tester);
        expect(
          editable.spellCheckConfiguration?.spellCheckEnabled ?? false,
          isFalse,
        );
        expect(editable.autocorrect, isTrue);
        expect(editable.enableSuggestions, isTrue);
      },
      variant: _ios,
    );
  });

  group('AC17 interim raw lines', () {
    testWidgets(
      'until the block painters land fence rule image and transclusion lines draw as raw text in fg2',
      (tester) async {
        // List and quote markers left this interim test with #305, which
        // hides them under drawn glyphs (live_preview_lists_test.dart).
        final image = '![photo.png](${_obj('photo.png')})';
        final person = [
          '- bullet with **bold**',
          '1. numbered',
          '- [ ] open task',
          '- [x] done task',
          '> quoted words',
          '```',
          'let x = 1;',
          '```',
          '---',
          image,
          '![[2026-11-29#^q1w2e3]]',
          'Plain end',
          '',
        ].join('\n');
        final rig = await pumpLivePreview(tester, person: person);
        await rig.unfocus(tester);
        final unit = _unit(tester, rig, 'P') * 0.5;

        final bold = _at(person, '**bold**');
        _expectHidden(
          tester,
          rig,
          bold,
          bold + 2,
          'item text tokens still hide',
        );

        for (final line in ['```', '---', image, '![[2026-11-29#^q1w2e3]]']) {
          final at = _at(person, '$line\n');
          for (var i = at; i < at + line.length; i++) {
            expect(
              rig.drawnStyleAt(tester, i).color,
              OmColors.fg2,
              reason: 'line "$line" at $i',
            );
          }
          _expectShown(tester, rig, at, at + line.length, line, unit: unit);
        }
        final close = _at(person, '```\n', from: _at(person, 'let x'));
        expect(rig.drawnStyleAt(tester, close).color, OmColors.fg2);
        _expectShown(
          tester,
          rig,
          close,
          close + 3,
          'closing fence',
          unit: unit,
        );
      },
      variant: _ios,
    );
  });

  group('AC18 existing edits through the new controller', () {
    testWidgets(
      'the accessory bar add photo and Return continuation work through the live preview controller',
      (tester) async {
        TextEditingController? photoController;
        final rig = await pumpLivePreview(
          tester,
          person: 'Eggs',
          overrides: [
            mobileAddPhotoProvider.overrideWithValue(
              (noteId, controller) => photoController = controller,
            ),
          ],
        );
        final controller = rig.controller(tester);
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 2);

        await tester.tap(find.byKey(const Key('mobile-accessory-checklist')));
        await tester.pump();
        expect(rig.text(tester), '- [ ] Eggs', reason: 'the bar edit landed');
        expect(rig.drawnSpan(tester).toPlainText(), '- [ ] Eggs');

        // The keyboard row scrolls sideways: bring the button into view.
        await tester.ensureVisible(
          find.byKey(const Key('mobile-accessory-photo')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('mobile-accessory-photo')));
        await tester.pump();
        expect(identical(photoController, controller), isTrue);

        // A platform Return at the end continues the task (#297).
        const end = '- [ ] Eggs'.length;
        await rig.caret(tester, end);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '- [ ] Eggs\n',
            selection: TextSelection.collapsed(offset: end + 1),
          ),
        );
        await tester.pump();
        expect(rig.text(tester), '- [ ] Eggs\n- [ ] ');
        expect(
          rig.editor.fieldSelection(tester),
          const TextSelection.collapsed(offset: '- [ ] Eggs\n- [ ] '.length),
        );
        expect(rig.drawnSpan(tester).toPlainText(), '- [ ] Eggs\n- [ ] ');
        expect(rig.contentChanges, hasLength(2), reason: 'bar edit, Return');
      },
      variant: _ios,
    );

    testWidgets(
      'the accessory bar web link writes its link through the live preview controller and draws it rendered',
      (tester) async {
        const person = 'Buy flour today\n';
        final rig = await pumpLivePreview(tester, person: person);
        await rig.attachKeyboard(tester);
        final flour = _at(person, 'flour');
        await rig.select(
          tester,
          TextSelection(baseOffset: flour, extentOffset: flour + 5),
        );

        await tester.ensureVisible(
          find.byKey(const Key('mobile-accessory-web-link')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('mobile-accessory-web-link')));
        await tester.pumpAndSettle();
        expect(find.byKey(mobileWebLinkDialogKey), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(mobileWebLinkUrlFieldKey),
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
          'example.com/flour',
        );
        await tester.pump();
        await tester.tap(find.byKey(mobileWebLinkAddKey));
        await tester.pumpAndSettle();

        const written = 'Buy [flour](https://example.com/flour) today\n';
        expect(rig.text(tester), written);
        expect(rig.drawnSpan(tester).toPlainText(), written);
        expect(rig.contentChanges, [written], reason: 'one change');
        final controller = rig.controller(tester);
        expect(controller.text, written);

        await rig.unfocus(tester);
        final link = _at(written, '[flour]');
        _expectHidden(tester, rig, link, link + 1, 'the opening bracket');
        final url = _at(written, '](https');
        _expectHidden(
          tester,
          rig,
          url,
          _at(written, ' today'),
          'the closing bracket and the url',
        );
        expect(
          rig.drawnStyleAt(tester, flour + 1).color,
          MobileMarkdownStyles.span(ReadSpanKind.link)!.color,
          reason: 'the link text draws in the link style',
        );
      },
      variant: _ios,
    );
  });
}
