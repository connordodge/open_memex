// WI #260 (B3) AC9, AC10 (Spec #248 Req 35; D8; board A2.2): below the
// body the read view shows the Note footer's "TOPICS" (each opens its Topic
// note) and "TAGS" (each opens its tag notes screen), then
// "BACKLINKS · <n>" with each backlink's title and excerpt (each opens its
// note).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  group('AC9 footer topics and tags', () {
    testWidgets('the footer shows TOPICS and TAGS chips below the body', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      final tags = find.text('TAGS', findRichText: true);
      await rig.reveal(tester, tags);

      final topics = shown(find.text('TOPICS', findRichText: true));
      expect(topics, findsOneWidget);
      expect(shown(tags), findsOneWidget);
      for (final chip in ['Baking', 'Kitchen', '#fermentation', '#weekly']) {
        expect(shownRichTextContaining(chip), findsOneWidget, reason: chip);
      }
      expect(spanStyleOf(tester, 'Baking').color, OmColors.accent);
      expect(
        spanStyleOf(tester, '#fermentation').fontFamily,
        contains('JetBrainsMono'),
      );
      expect(
        tester.getTopLeft(topics).dy,
        greaterThan(tester.getTopLeft(shown(find.text(readNoteTitle))).dy),
      );
      expect(shownRichTextContaining('~about'), findsNothing);
      expect(shownRichTextContaining('memex:topics'), findsNothing);
    }, variant: _ios);

    testWidgets('tapping a footer topic opens that Topic note', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      await rig.reveal(
        tester,
        find.textContaining('Baking', findRichText: true),
      );
      final getsBefore = rig.shell.noteGets(bakingNoteId);

      await tapText(tester, 'Baking');

      expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
        readNoteId,
        bakingNoteId,
      ], reason: 'opened through MobileSelection');
      expect(rig.state.visibleNoteId, bakingNoteId);
      expect(rig.shell.noteGets(bakingNoteId), getsBefore + 1);
      expect(
        shownRichTextContaining('Everything about baking bread.'),
        findsOneWidget,
      );
    }, variant: _ios);

    testWidgets('tapping a footer tag opens its tag notes screen', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      await rig.reveal(
        tester,
        find.textContaining('#fermentation', findRichText: true),
      );

      await tapText(tester, '#fermentation');

      expect(rig.state.tab, MobileTab.tags, reason: 'the Tags tab');
      expect(
        rig.state.stackOf(MobileTab.tags),
        isEmpty,
        reason: 'the Tags root shows the tag notes screen',
      );
      expect(
        shown(find.text('#fermentation')),
        findsOneWidget,
        reason: 'the tag notes screen of #fermentation (WI #259)',
      );
      expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
        readNoteId,
      ], reason: 'the Topics stack is kept');
    }, variant: _ios);
  });

  group('AC10 backlinks', () {
    testWidgets('BACKLINKS lists each backlink title and excerpt', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      final eyebrow = find.text('BACKLINKS · 3', findRichText: true);
      await rig.reveal(tester, eyebrow);
      await rig.reveal(
        tester,
        find.textContaining(readBacklinks.last.excerpt, findRichText: true),
      );

      expect(shown(eyebrow), findsOneWidget);
      for (final b in readBacklinks) {
        final title = shownRichTextContaining(b.title);
        final excerpt = shownRichTextContaining(b.excerpt);
        expect(title, findsOneWidget, reason: b.title);
        expect(excerpt, findsOneWidget, reason: b.excerpt);
        expect(
          tester.getTopLeft(title).dy,
          lessThan(tester.getTopLeft(excerpt).dy),
          reason: 'title over its excerpt',
        );
      }
      expect(
        tester.getTopLeft(shown(eyebrow)).dy,
        greaterThan(tester.getTopLeft(shownRichTextContaining('#weekly')).dy),
        reason: 'backlinks below the footer',
      );
    }, variant: _ios);

    testWidgets('tapping a backlink opens its note', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      await rig.reveal(
        tester,
        find.textContaining('Bread baking', findRichText: true),
      );
      final getsBefore = rig.shell.noteGets(breadNoteId);

      await tapText(tester, 'Bread baking');

      expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
        readNoteId,
        breadNoteId,
      ], reason: 'opened through MobileSelection');
      expect(rig.shell.noteGets(breadNoteId), getsBefore + 1);
      expect(
        shownRichTextContaining('Use the Sourdough starter at its peak'),
        findsOneWidget,
      );
    }, variant: _ios);
  });
}
