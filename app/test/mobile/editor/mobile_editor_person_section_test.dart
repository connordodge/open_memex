// WI #261 (B4, Req 38, pack 261 "Conflicts / notes"): the mobile editor
// edits only the person section of a note. The field shows the text above
// the footer (`split`), saving puts the footer back (`join`) byte for
// byte, transclusion lines are plain editable text, and the field draws its
// markdown in live preview through `buildTextSpan` (#304).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// The footer a daily body gets for chip [chip].
String _dailyFooter(String chip) => '<!-- memex:topics -->\n[[$chip~about]]\n';

void main() {
  holdFontFetches();

  group('AC1 person section helpers', () {
    test(
      'mobilePersonText of a topic note is the text above its Note footer',
      () {
        expect(
          mobilePersonText(wi261TopicBody, isDaily: false),
          wi261TopicPerson,
        );
      },
    );

    test('mobileBodyWithPerson of a topic note keeps the Note footer bytes exactly', () {
      final person = mobilePersonText(wi261TopicBody, isDaily: false);
      expect(
        mobileBodyWithPerson(wi261TopicBody, person, isDaily: false),
        wi261TopicBody,
        reason: 'a footer fixture round-trips',
      );
      final edited = '${person}Bake on Sunday\n';
      expect(
        mobileBodyWithPerson(wi261TopicBody, edited, isDaily: false),
        '$edited$wi261TopicFooter',
      );
      expect(
        mobileBodyWithPerson(wi261TopicBody, 'No newline', isDaily: false),
        'No newline\n$wi261TopicFooter',
        reason: 'the footer starts on its own line',
      );
    });

    test('mobilePersonText of a daily note is the person section above the Topics marker', () {
      expect(mobilePersonText(wi261TodayBody, isDaily: true), wi261TodayPerson);
    });

    test('mobileBodyWithPerson of a daily note keeps its footer chips', () {
      final chip = ['Garden', 'plan'].join(' ');
      final body = '$wi261TodayPerson${_dailyFooter(chip)}';
      final person = 'Planted ${'garlic'}\n';
      expect(
        mobileBodyWithPerson(body, person, isDaily: true),
        '$person${_dailyFooter(chip)}',
      );
      expect(
        mobileBodyWithPerson(
          body,
          mobilePersonText(body, isDaily: true),
          isDaily: true,
        ),
        body,
      );
    });

    test('a note without a footer is all person text and saves as typed', () {
      const body = 'Only person text\nand a second line\n';
      expect(mobilePersonText(body, isDaily: false), body);
      expect(
        mobileBodyWithPerson(body, 'Changed\n', isDaily: false),
        'Changed\n',
      );
    });

    test('a dated transclusion line and a fenced marker stay in the topic person text', () {
      const person =
          'Intro\n'
          '![[2026-10-19#^et8g8y]]\n'
          '```\n'
          '<!-- memex:topics -->\n'
          '```\n'
          'Outro\n';
      final body = '$person$wi261TopicFooter';
      expect(mobilePersonText(body, isDaily: false), person);
      expect(mobileBodyWithPerson(body, person, isDaily: false), body);
    });
  });

  group('AC1 plain markdown field', () {
    testWidgets(
      'the note editor is a plain multiline TextField in Inter Tight 17 showing the person section',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);

        expect(rig.field, findsOneWidget);
        final field = rig.fieldWidget(tester);
        expect(field.maxLines, isNull, reason: 'multiline');
        final style = field.style!;
        expect(style.fontFamily, contains('InterTight'));
        expect(style.fontSize, 17);
        expect(style.height, closeTo(1.53, 0.005));
        expect(style.color, OmColors.fg0);
        expect(field.cursorColor, OmColors.accent);
        expect(field.cursorWidth, 2);
        expect(rig.fieldText(tester), wi261TopicPerson);
      },
      variant: _ios,
    );

    testWidgets(
      'saving the edited person section sends the body with the Note footer bytes kept',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);

        final typed = '$wi261TopicPerson- [ ] Bake on Sunday\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);

        expect(rig.savedBodies(wi261TopicNote), ['$typed$wi261TopicFooter']);
      },
      variant: _ios,
    );

    testWidgets(
      'the Today field draws list markers fg2 and wikilink titles and tags accent in live preview',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => serveNoteTitles(r, {
            '01M6B6SRDGH0000000000000A3': 'Sourdough starter',
          }),
        );
        expect(rig.fieldText(tester), wi261TodayPerson);

        final field = rig.fieldWidget(tester);
        final style = field.style!;
        final span = field.controller!.buildTextSpan(
          context: tester.element(rig.field),
          style: style,
          withComposing: false,
        );
        final runs = styledRuns(span);
        expect(span.toPlainText(), wi261TodayPerson);
        Color? colorAt(int i) => styleAt(runs, i).color;
        const text = wi261TodayPerson;

        // #305: a list marker is hidden in the field (its glyph is the
        // decoration layer's, drawn fg2 there).
        double? sizeAt(int i) => styleAt(runs, i).fontSize;
        expect(sizeAt(0), 0, reason: 'the "-" of a task marker is hidden');
        expect(sizeAt(3), 0, reason: 'the "x" of "[x]" is hidden');
        expect(
          colorAt(text.indexOf('Feed')),
          OmColors.fg2,
          reason: 'a done task text is fg2',
        );
        final link = text.indexOf('[[Sourdough starter]]');
        expect(colorAt(link + 2), OmColors.accent, reason: 'wikilink title');
        expect(
          colorAt(link + '[[Sourdough starter'.length - 1),
          OmColors.accent,
        );
        final open = text.indexOf('- [ ] Order');
        expect(sizeAt(open + 3), 0, reason: 'the "[ ]" box is hidden');
        expect(colorAt(text.indexOf('Order')), OmColors.fg0);
        final tag = text.indexOf('#errands');
        expect(colorAt(tag), OmColors.accent, reason: 'the tag "#"');
        expect(colorAt(tag + 1), OmColors.accent, reason: 'the tag name');
        expect(colorAt(text.indexOf('library')), OmColors.fg0);
      },
      variant: _ios,
    );

    testWidgets(
      'a heading marker draws as a heading off its line and never as a tag',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);

        final field = rig.fieldWidget(tester);
        final span = field.controller!.buildTextSpan(
          context: tester.element(rig.field),
          style: field.style,
          withComposing: false,
        );
        final runs = styledRuns(span);
        expect(span.toPlainText(), wi261TopicPerson);
        expect(
          styleAt(runs, 0).color,
          isNot(OmColors.accent),
          reason: 'the first "#"',
        );
        expect(
          styleAt(runs, 1).color,
          isNot(OmColors.accent),
          reason: 'the second "#"',
        );
        expect(styleAt(runs, 0).fontSize, 0, reason: 'the first "#" is hidden');
        expect(
          styleAt(runs, 1).fontSize,
          0,
          reason: 'the second "#" is hidden',
        );
        final heading = styleAt(runs, wi261TopicPerson.indexOf('Feeding'));
        expect(heading.color, isNot(OmColors.accent), reason: 'heading text');
        expect(heading.fontWeight, FontWeight.w600, reason: 'heading text');
        final bullet = wi261TopicPerson.indexOf('- 50 g');
        expect(styleAt(runs, bullet).fontSize, 0, reason: 'bullet is hidden');
        expect(
          styleAt(runs, wi261TopicPerson.indexOf('starter,')).color,
          OmColors.fg0,
        );
      },
      variant: _ios,
    );
  });

  group('AC2 footer never in the field', () {
    testWidgets(
      'the Today field never shows the footer marker or chip lines before or after a save',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        expect(rig.fieldText(tester), wi261TodayPerson);

        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);

        expect(rig.savedBodies(wi261TodayNote), [
          '$typed${_dailyFooter('Garden plan')}',
        ]);
        final shown = rig.fieldText(tester);
        expect(shown, typed, reason: 'the save never refills the field');
        expect(shown, isNot(contains('<!-- memex:topics -->')));
        expect(shown, isNot(contains('[[Garden plan~about]]')));
      },
      variant: _ios,
    );

    testWidgets(
      'the topic note field never shows its Note footer before or after a save',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);
        expect(rig.fieldText(tester), isNot(contains('<!-- memex:topics')));
        expect(rig.fieldText(tester), isNot(contains('[[Bread~about]]')));
        expect(rig.fieldText(tester), isNot(contains('#baking')));

        await rig.type(tester, '${wi261TopicPerson}More rye\n');
        await rig.advance(tester, _debounce);

        expect(rig.patches(wi261TopicNote), hasLength(1));
        expect(rig.fieldText(tester), '${wi261TopicPerson}More rye\n');
      },
      variant: _ios,
    );
  });

  group('AC3 transclusion lines are text', () {
    testWidgets('a transclusion line shows verbatim in the field', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);

      expect(rig.fieldText(tester).split('\n'), contains(wi261Transclusion));
    }, variant: _ios);

    testWidgets('editing the transclusion line saves the edited line', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);

      final edited = wi261TopicPerson.replaceFirst(
        wi261Transclusion,
        '![[Feeding schedule#^b2]] and more',
      );
      await rig.type(tester, edited);
      await rig.advance(tester, _debounce);

      final saved = rig.savedBodies(wi261TopicNote).single;
      expect(saved, '$edited$wi261TopicFooter');
      expect(saved, isNot(contains('#^b1]]')));
    }, variant: _ios);

    testWidgets('deleting the transclusion line saves the body without it', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);

      final without = wi261TopicPerson.replaceFirst('$wi261Transclusion\n', '');
      await rig.type(tester, without);
      await rig.advance(tester, _debounce);

      expect(rig.savedBodies(wi261TopicNote), ['$without$wi261TopicFooter']);
    }, variant: _ios);
  });
}
