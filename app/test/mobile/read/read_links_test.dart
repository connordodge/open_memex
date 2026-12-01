// WI #260 (B3) AC4, AC5, AC8 (Spec #248 Req 32, 34; D8; ruling Q1 create
// seam; board A2.5): a resolved Wikilink opens its note through
// MobileSelection; an unresolved one asks "No note called <title>." /
// "Create it?", whose Cancel does nothing and whose Create calls
// `onCreateFromUnresolved` (a no-op when unwired); an external link opens
// through `urlOpenerProvider`, exactly as written.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/read/read_view.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _alertTitle = 'No note called Bakers percentages.';

void main() {
  holdFontFetches();

  group('AC4 resolved wikilink', () {
    testWidgets(
      'tapping a resolved wikilink opens its note through MobileSelection',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
          readNoteId,
        ]);
        final getsBefore = rig.shell.noteGets(ryeNoteId);

        await tapText(tester, 'Rye ratios');

        expect(rig.state.tab, MobileTab.topics);
        expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
          readNoteId,
          ryeNoteId,
        ], reason: 'pushed onto the stack (MobileSelection.open)');
        expect(rig.state.visibleNoteId, ryeNoteId);
        expect(rig.shell.noteGets(ryeNoteId), getsBefore + 1);
        expect(
          shownRichTextContaining('Rye takes more water than white flour.'),
          findsOneWidget,
        );
        expect(find.text(_alertTitle), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('back from the linked note shows the read view again', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      await tapText(tester, 'Rye ratios');
      expect(rig.state.visibleNoteId, ryeNoteId);

      await tapShown(tester, find.byKey(mobileNavBackKey));

      expect(rig.state.visibleNoteId, readNoteId);
      expect(
        shownRichTextContaining('Keep it at 24°C until it peaks.'),
        findsOneWidget,
      );
    }, variant: _ios);
  });

  group('AC5 unresolved wikilink', () {
    testWidgets(
      'tapping an unresolved wikilink shows the create prompt and Cancel does nothing',
      (tester) async {
        final created = <String>[];
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            mobileReadViewSlotProvider.overrideWithValue(
              (noteId) =>
                  ReadView(noteId: noteId, onCreateFromUnresolved: created.add),
            ),
          ],
        );
        await rig.openNote(tester, readNoteId);
        final stackBefore = rig.state.stackOf(MobileTab.topics);
        final requestsBefore = rig.requests.length;

        await tapText(tester, 'Bakers percentages');

        expect(find.text(_alertTitle), findsOneWidget);
        expect(find.text('Create it?'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Create'), findsOneWidget);

        await tapShown(tester, find.text('Cancel'));

        expect(find.text(_alertTitle), findsNothing, reason: 'closed');
        expect(find.text('Create it?'), findsNothing);
        expect(rig.requests.length, requestsBefore, reason: '0 requests');
        expect(created, isEmpty, reason: '0 callback calls');
        expect(rig.state.stackOf(MobileTab.topics), stackBefore);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'Create in the unresolved prompt calls onCreateFromUnresolved once with the title',
      (tester) async {
        final created = <String>[];
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            mobileReadViewSlotProvider.overrideWithValue(
              (noteId) =>
                  ReadView(noteId: noteId, onCreateFromUnresolved: created.add),
            ),
          ],
        );
        await rig.openNote(tester, readNoteId);

        await tapText(tester, 'Bakers percentages');
        expect(find.text(_alertTitle), findsOneWidget);
        await tapShown(tester, find.text('Create'));

        expect(created, ['Bakers percentages']);
        expect(find.text(_alertTitle), findsNothing, reason: 'closed');
      },
      variant: _ios,
    );

    testWidgets(
      'with no callback wired Create closes the prompt and does nothing else',
      (tester) async {
        // WI #263 (B6) wires onCreateFromUnresolved in the default slot; this
        // test keeps the plain read view with no callback.
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            mobileReadViewSlotProvider.overrideWithValue(
              (noteId) => ReadView(noteId: noteId),
            ),
          ],
        );
        await rig.openNote(tester, readNoteId);
        final stackBefore = rig.state.stackOf(MobileTab.topics);

        await tapText(tester, 'Bakers percentages');
        expect(find.text(_alertTitle), findsOneWidget);
        final requestsBefore = rig.requests.length;
        await tapShown(tester, find.text('Create'));

        expect(find.text(_alertTitle), findsNothing, reason: 'closed');
        expect(rig.requests.length, requestsBefore, reason: '0 requests');
        expect(rig.state.stackOf(MobileTab.topics), stackBefore);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC8 external link', () {
    testWidgets(
      'tapping an external link opens the url exactly as written once',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final requestsBefore = rig.requests.length;

        await tapText(tester, 'the rye guide');

        expect(rig.opener.opened, ['https://example.com/rye']);
        expect(rig.requests.length, requestsBefore);
        expect(rig.state.visibleNoteId, readNoteId);
      },
      variant: _ios,
    );

    testWidgets('an external url keeps its query and case as written', (
      tester,
    ) async {
      const url = 'https://Example.com/Rye?ratio=80%2F20&x=1';
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      rig.shell.typeUnsaved('Read [the ratio chart]($url) first.\n');
      await settleMobile(tester);

      await tapText(tester, 'the ratio chart');

      expect(rig.opener.opened, [url]);
    }, variant: _ios);
  });
}
