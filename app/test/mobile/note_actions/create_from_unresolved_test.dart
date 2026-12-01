// WI #263 (B6, Spec #248 Req 32, 44a; board A2.5; pack 263 "A2.5
// Unresolved wikilink alert"; ruling Q1): Create in the read view's
// unresolved Wikilink prompt (B3's) reaches B3's `onCreateFromUnresolved`
// seam, which B6 wires in `note_screen.dart`'s read view slot: it creates a
// note with that title (one `addNote`) and opens it in the editor. While
// the server is unreachable the prompt's Create is disabled with "Needs a
// connection to nas".
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart' show tapText;
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// "Sourdough starter" open in the read view from the Notes list, then its
/// unresolved Wikilink "Bakers percentages" tapped (the A2.5 prompt up).
Future<NoteActionsRig> _wi263Prompt(
  WidgetTester tester, {
  bool offline = false,
  void Function(Wi263Server server)? setup,
}) async {
  final rig = await pumpNoteActions(tester, setup: setup);
  await rig.openFromNotes(tester, wi263Sourdough);
  expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
  if (offline) await rig.goOffline(tester);
  await tapText(tester, wi263Unresolved);
  expect(
    shown(find.byKey(wi263UnresolvedAlertKey)),
    findsOneWidget,
    reason: 'the A2.5 prompt is up',
  );
  return rig;
}

void main() {
  holdFontFetches();

  group('AC3 create from an unresolved Wikilink', () {
    testWidgets(
      'Create in the unresolved wikilink prompt for Bakers percentages creates that note once and opens it in the editor',
      (tester) async {
        final rig = await _wi263Prompt(tester);

        await tapShown(tester, find.byKey(wi263UnresolvedCreateKey));

        expect(rig.creates, hasLength(1));
        expect(rig.creates.single['title'], wi263Unresolved);
        final created = wi263CreatedIds.first;
        expect(rig.server.notes[created]?.title, wi263Unresolved);
        expect(find.byKey(wi263UnresolvedAlertKey), findsNothing);
        expect(rig.state.visibleNoteId, created);
        expect(rig.activeNoteId, created);
        expect(rig.editorState.title, wi263Unresolved);
        expect(rig.field, findsOneWidget, reason: 'opened in the editor');
        expect(rig.state.tab, MobileTab.notes);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'a refused create from the unresolved prompt shows Could not create note and keeps the note open',
      (tester) async {
        final rig = await _wi263Prompt(
          tester,
          setup: (server) => server.refuseCreate = (
            status: 400,
            code: 'invalid_argument',
            message: 'title is reserved',
          ),
        );

        await tapShown(tester, find.byKey(wi263UnresolvedCreateKey));

        expect(rig.creates, hasLength(1));
        expect(
          rig.writeError(tester),
          'Could not create note: title is reserved',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC12 offline', () {
    testWidgets(
      'with the server unreachable the unresolved prompt Create is disabled with Needs a connection to nas and creates nothing',
      (tester) async {
        final rig = await _wi263Prompt(tester, offline: true);
        final alert = shown(find.byKey(wi263UnresolvedAlertKey));

        expect(
          find.descendant(of: alert, matching: find.text(wi263Offline)),
          findsOneWidget,
        );
        await tester.tap(shown(find.byKey(wi263UnresolvedCreateKey)));
        await settleMobile(tester);

        expect(rig.creates, isEmpty);
        expect(rig.noteWrites, 0);
        expect(
          shown(find.byKey(wi263UnresolvedAlertKey)),
          findsOneWidget,
          reason: 'a disabled Create does not close the prompt',
        );
        expect(rig.state.visibleNoteId, wi263Sourdough);
      },
      variant: _ios,
    );
  });
}
