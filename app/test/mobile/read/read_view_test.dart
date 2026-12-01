// WI #260 (B3) AC2, AC3, AC7, AC13, AC14 (Spec #248 Req 31, 33a, 37; D13;
// boards A2.1, A2.2; pack 260): the read view renders the editor
// controller's text of the visible note, as drawn; a tap on plain body
// text or "Edit" enters the note screen's editor slot and its onDone
// returns; links, checkboxes and images act instead of entering Edit; only
// Today's daily note never opens in it.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  group('AC2 renders the editor controller text', () {
    testWidgets(
      'the read view shows the server body when there is no local edit',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(
          shownRichTextContaining('Keep it at 24°C until it peaks.'),
          findsOneWidget,
        );
        expect(shownRichTextContaining('Order more rye flour'), findsOneWidget);
        expect(rig.contentMd, readNoteBody, reason: 'the server copy');
      },
      variant: _ios,
    );

    testWidgets(
      'after a local unsent edit the read view shows the local text and keeps no copy',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(
          shownRichTextContaining('Keep it at 24°C until it peaks.'),
          findsOneWidget,
        );

        rig.shell.typeUnsaved(
          readNoteBody.replaceFirst(
            'Keep it at 24°C until it peaks.',
            'Keep it near the oven tonight.',
          ),
        );
        await settleMobile(tester);

        expect(
          shownRichTextContaining('Keep it near the oven tonight.'),
          findsOneWidget,
        );
        expect(
          shownRichTextContaining('Keep it at 24°C until it peaks.'),
          findsNothing,
        );
        expect(rig.saves(readNoteId), isEmpty, reason: 'still unsent');
        expect(
          rig.read(editorControllerProvider).status,
          SaveStatus.dirty,
          reason: 'the read view did not save',
        );

        // A second change lands too: the view follows the controller, never
        // a copy taken when it first built.
        rig.shell.typeUnsaved(
          readNoteBody.replaceFirst(
            'Smell is the best timer.',
            'Bubbles are the best timer.',
          ),
        );
        await settleMobile(tester);
        expect(
          shownRichTextContaining('Bubbles are the best timer.'),
          findsOneWidget,
        );
        expect(
          shownRichTextContaining('Keep it at 24°C until it peaks.'),
          findsOneWidget,
        );
      },
      variant: _ios,
    );
  });

  group('AC3 A2.1 and A2.2 as drawn', () {
    testWidgets('the read view shows the meta line and the Newsreader title', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      final meta = shown(find.text('topic note · updated 2 hours ago'));
      expect(meta, findsOneWidget);
      final metaStyle = textStyleOf(tester, meta);
      expect(metaStyle.fontFamily, contains('JetBrainsMono'));
      expect(metaStyle.fontSize, moreOrLessEquals(13));
      expect(metaStyle.color, OmColors.fg2);

      final title = shown(find.text(readNoteTitle));
      expect(title, findsOneWidget);
      final titleStyle = textStyleOf(tester, title);
      expect(titleStyle.fontFamily, contains('Newsreader'));
      expect(titleStyle.fontSize, moreOrLessEquals(32));
      expect(titleStyle.fontWeight, FontWeight.w500);
      expect(titleStyle.color, OmColors.fg0);

      expect(
        tester.getTopLeft(meta).dy,
        lessThan(tester.getTopLeft(title).dy),
        reason: 'meta above the title',
      );
      expect(rig.read(mobileSelectionProvider).top?.noteId, readNoteId);
    }, variant: _ios);

    testWidgets(
      'headings bullets and tasks render with checked tasks styled done',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        final heading = spanStyleOf(tester, 'Feeding');
        expect(heading.fontFamily, contains('InterTight'));
        expect(heading.fontSize, moreOrLessEquals(21));
        expect(heading.fontWeight, FontWeight.w600);
        expect(heading.color, OmColors.fg0);
        expect(
          shownRichTextContaining('##'),
          findsNothing,
          reason: 'heading markers are not shown',
        );

        expect(shownRichTextContaining('Discard all but 50 g'), findsOneWidget);
        expect(shownRichTextContaining('•'), findsWidgets, reason: 'markers');
        expect(shownRichTextContaining('Mix the levain'), findsOneWidget);

        final open = spanStyleOf(tester, 'Order more rye flour');
        final done = spanStyleOf(tester, 'Label the jar with the feed time');
        expect(open.color, OmColors.fg0);
        expect(done.color, OmColors.fg2);
        expect(shownRichTextContaining('[x]'), findsNothing);
        expect(shownRichTextContaining('[ ]'), findsNothing);
        expect(shown(find.byKey(readTaskKey(5))), findsOneWidget);
        expect(shown(find.byKey(readTaskKey(6))), findsOneWidget);
        expect(
          tester.getSize(find.byKey(readTaskKey(5))).height,
          greaterThanOrEqualTo(44),
        );
      },
      variant: _ios,
    );

    testWidgets('code spans and code blocks are the only mono body text', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      expect(
        spanStyleOf(tester, '100 g').fontFamily,
        contains('JetBrainsMono'),
      );
      expect(
        spanStyleOf(tester, ' water. See ').fontFamily,
        contains('InterTight'),
      );
      expect(
        spanStyleOf(tester, 'Keep it at 24°C until it peaks.').fontFamily,
        contains('InterTight'),
      );
      expect(
        spanStyleOf(tester, 'Smell is the best timer.').fontFamily,
        isNot(contains('JetBrainsMono')),
      );
      await rig.reveal(
        tester,
        find.textContaining('feed: 50/50/50', findRichText: true),
      );
      expect(
        spanStyleOf(tester, 'feed: 50/50/50').fontFamily,
        contains('JetBrainsMono'),
      );
      expect(shownRichTextContaining('```'), findsNothing);
    }, variant: _ios);

    testWidgets(
      'links render resolved in accent unresolved grey underlined and external blue underlined',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        final resolved = spanStyleOf(tester, 'Rye ratios');
        expect(resolved.color, OmColors.accent);

        final unresolved = spanStyleOf(tester, 'Bakers percentages');
        expect(unresolved.color, OmColors.fg2);
        expect(unresolved.decoration, TextDecoration.underline);

        final external = spanStyleOf(tester, 'the rye guide');
        expect(external.color, OmColors.info);
        expect(external.decoration, TextDecoration.underline);

        expect(shownRichTextContaining('[['), findsNothing);
        expect(shownRichTextContaining('](https'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a table sits in a horizontal scrollable with no overflow at 390 wide',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final cell = find.text('100% white', findRichText: true);
        await rig.reveal(tester, cell);

        expect(shown(cell), findsOneWidget);
        for (final text in ['Flour', 'Water', 'Result', 'dense, sour']) {
          expect(find.text(text, findRichText: true), findsOneWidget);
        }
        final horizontal = find.ancestor(
          of: cell,
          matching: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
          ),
        );
        expect(horizontal, findsOneWidget);
        expect(
          tester.getSize(horizontal).width,
          lessThanOrEqualTo(390),
          reason: 'the viewport fits the window',
        );
        expect(shownRichTextContaining('|---'), findsNothing);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
      variant: _ios,
    );

    testWidgets('an excerpt card is headed by its source day', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      final body = find.text(readExcerptText, findRichText: true);
      await rig.reveal(tester, body);

      expect(shown(body), findsOneWidget);
      final header = shown(find.text('2026-11-28', findRichText: true));
      expect(header, findsOneWidget);
      expect(
        tester.getTopLeft(header).dy,
        lessThan(tester.getTopLeft(body).dy),
        reason: 'the day heads the card',
      );
      expect(shownRichTextContaining('![['), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: _ios);
  });

  group('AC7 tap precedence', () {
    testWidgets('a tap on plain body text enters the editor slot', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);

      await tapText(tester, 'Keep it at 24°C until it peaks.');

      expect(shown(find.byKey(editorStandInKey(readNoteId))), findsOneWidget);
      expect(find.byKey(readViewKey), findsNothing);
    }, variant: _ios);

    testWidgets('a tap on an external link acts and does not enter edit', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      await tapText(tester, 'the rye guide');

      expect(rig.opener.opened, ['https://example.com/rye']);
      expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets('a tap on a task checkbox acts and does not enter edit', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      await tapShown(tester, find.byKey(readTaskKey(5)));

      expect(rig.contentMd, contains('- [x] Order more rye flour'));
      expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets('a tap on a wikilink acts and does not enter edit', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      await tapText(tester, 'Rye ratios');

      expect(rig.state.top?.noteId, ryeNoteId);
      expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      expect(find.byKey(editorStandInKey(ryeNoteId)), findsNothing);
    }, variant: _ios);

    testWidgets('a tap on an inline image does not enter edit', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, photoNoteId);
      final image = shown(find.byKey(readImageKey(readImageName)));
      expect(image, findsOneWidget);

      await tester.tap(image);
      await settleMobile(tester);

      expect(find.byKey(editorStandInKey(photoNoteId)), findsNothing);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);
    }, variant: _ios);
  });

  group('AC13 Edit and Done', () {
    testWidgets(
      'Edit switches the note screen to its editor slot with the note id',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);

        await tapShown(tester, find.text('Edit'));

        expect(shown(find.byKey(editorStandInKey(readNoteId))), findsOneWidget);
        expect(rig.log.onDone.keys, contains(readNoteId));
        expect(find.byKey(readViewKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'onDone returns to the read view showing the text edited through onContentChanged',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await tapText(tester, 'Keep it at 24°C until it peaks.');
        expect(shown(find.byKey(editorStandInKey(readNoteId))), findsOneWidget);

        await tester.enterText(
          find.byKey(editorFieldKey(readNoteId)),
          readNoteBody.replaceFirst(
            'Smell is the best timer.',
            'Added from the editor.',
          ),
        );
        await settleMobile(tester);
        rig.log.onDone[readNoteId]!();
        await settleMobile(tester);

        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(
          shownRichTextContaining('Added from the editor.'),
          findsOneWidget,
        );
        expect(
          shownRichTextContaining('Smell is the best timer.'),
          findsNothing,
        );
      },
      variant: _ios,
    );
  });

  group('AC14 Today never opens in the read view', () {
    testWidgets(
      'Today daily note is not shown in the read view but other daily notes are',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        expect(rig.state.tab, MobileTab.today);
        unawaited(rig.selection.showToday(shellDailyNote));
        await settleMobile(tester);
        expect(rig.state.visibleNoteId, shellDailyNote);
        expect(find.byKey(readViewKey), findsNothing, reason: 'Today');

        await rig.openNote(tester, shellDailyNote, tab: MobileTab.days);

        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(
          shownRichTextContaining('Played the prototype for an hour.'),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('every other note opens in the read view', (tester) async {
      final rig = await pumpMobileRead(tester);
      for (final (tab, id, text) in [
        (MobileTab.topics, bakingNoteId, 'Everything about baking bread.'),
        (MobileTab.notes, ryeNoteId, 'Rye takes more water than white flour.'),
      ]) {
        await rig.openNote(tester, id, tab: tab);
        expect(shown(find.byKey(readViewKey)), findsOneWidget, reason: id);
        expect(shownRichTextContaining(text), findsOneWidget, reason: id);
      }
    }, variant: _ios);
  });
}
