// WI #263 (B6, Spec #248 Testing Strategy J2, User Story 6; ruling Q2: J2
// moved here from B3): the read and edit journey on the real Mobile app
// (B1's shell, B2's lists, B3's read view, B4's editor and Today) over a
// FakeVaultServer that stores the notes. The person starts in Today, opens
// a day's note in the read view, taps its Wikilink "Sourdough starter", the
// linked note's read view opens; "Edit", type, "Done": the read view shows
// the new text and the server has it. Stable Keys and visible text only.
//
// Today's root is B4's editor, whose Wikilinks are not tappable, and the
// Days list's Today row goes to the Today tab; the journey reaches a day's
// read view through the Days list's dated row (yesterday), which links the
// same note.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../support/font_fetch_hold.dart';
import '../support/mobile_note_actions_rig.dart';
import '../support/mobile_read_rig.dart' show tapText;
import '../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The journey's robot: one method per step, Keys and visible text only.
class _J2Robot {
  _J2Robot(this.tester, this.rig);

  final WidgetTester tester;
  final NoteActionsRig rig;

  void expectToday() {
    expect(rig.state.tab, MobileTab.today);
    expect(shown(find.byKey(const Key('mobile-today-screen'))), findsOneWidget);
    expect(rig.editable(tester).controller.text, wi263TodayBody);
  }

  Future<void> openDay(String date) async {
    await rig.tapTab(tester, MobileTab.days);
    await tapShown(tester, find.byKey(wi263DaysRowKey(date)));
    expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
  }

  Future<void> tapWikilink(String title) => tapText(tester, title);

  void expectReadView(String noteId, String text) {
    expect(rig.state.visibleNoteId, noteId);
    expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
    expect(
      shown(find.textContaining(text, findRichText: true)),
      findsWidgets,
      reason: 'the read view shows "$text"',
    );
  }

  Future<void> edit() async {
    await rig.tapEdit(tester);
    expect(rig.field, findsOneWidget, reason: 'the editor is shown');
  }

  Future<void> type(String text) => rig.type(tester, text);

  Future<void> done() => tapShown(tester, find.byKey(wi263DoneKey));
}

void main() {
  holdFontFetches();

  testWidgets(
    'J2 from Today a Wikilink opens the read view then Edit type and Done shows the new text and the server has it',
    (tester) async {
      final rig = await pumpNoteActions(tester);
      final robot = _J2Robot(tester, rig);
      const edited =
          'Feed it at nine and at nine.\n'
          'See [[Bakers percentages]] for the ratios.\n'
          'Discard half before each feed.\n';

      robot.expectToday();
      await robot.openDay(wi263Yesterday);
      robot.expectReadView(wi263YesterdayNote, 'Moved the');

      await robot.tapWikilink(wi263SourdoughTitle);
      robot.expectReadView(wi263Sourdough, 'Feed it at nine and at nine.');

      await robot.edit();
      await robot.type(edited);
      await robot.done();

      robot.expectReadView(wi263Sourdough, 'Discard half before each feed.');
      expect(rig.field, findsNothing, reason: 'Done left the editor');
      expect(rig.server.notes[wi263Sourdough]!.body, edited);
      expect(
        rig.server.notes[wi263Sourdough]!.version,
        wi263SourdoughVersion + 1,
      );
      expect(rig.patches(wi263Sourdough), hasLength(1));
      expect(rig.queued(wi263Sourdough), isNull, reason: 'nothing unsent');
      expect(tester.takeException(), isNull);
    },
    variant: _ios,
  );
}
