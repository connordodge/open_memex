// WI #263 (B6, Spec #248 Req 44, 44a; pack 263; review r2 F1): a title typed
// in the editor and not renamed to yet when the connection is gone as the
// person leaves the note (Back) renames nothing and says "Needs a connection
// to <server>" in the refused-write alert, as the same title left while the
// server is unreachable does anywhere else. The alert is shown after the
// frame that closed the editor, never while that frame disposes the title
// field (the framework forbids pushing a route there).
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_shell_rig.dart' show mobileNavBackKey, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _typedBody = 'Feed it at ten.\nKeep the jar warm.\n';

Future<NoteActionsRig> _wi263Editing(WidgetTester tester) async {
  final rig = await pumpNoteActions(tester);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.tapEdit(tester);
  expect(rig.titleField, findsOneWidget);
  return rig;
}

Future<void> _typeTitle(
  WidgetTester tester,
  NoteActionsRig rig,
  String title,
) async {
  await tester.enterText(rig.titleField, title);
  await tester.pump();
}

Future<void> _back(WidgetTester tester) =>
    tapShown(tester, find.byKey(mobileNavBackKey));

void main() {
  holdFontFetches();

  group('F1 a title typed then Back with the connection gone', () {
    testWidgets(
      'a title typed then Back with the connection dropping on the flushed save renames nothing and shows Needs a connection',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.type(tester, _typedBody);
        await _typeTitle(tester, rig, wi263NewTitle);
        // The connection dropped and no request has failed yet: the flushed
        // save fails and is queued.
        rig.server.failure = FakeServerFailure.refused;

        await _back(tester);
        await rig.advance(tester);

        expect(rig.writeError(tester), 'Could not rename note: $wi263Offline');
        expect(
          rig.server.notes[wi263Sourdough]!.title,
          wi263SourdoughTitle,
          reason: 'not renamed',
        );
        expect(rig.queued(wi263Sourdough), isNotNull, reason: 'text queued');
        expect(
          rig.queued(wi263Sourdough)!.sendTitle,
          isNot(wi263NewTitle),
          reason: 'the rename is not queued with it',
        );

        // Nothing renames it later.
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        await rig.goOnline(tester);
        await rig.advance(tester, const Duration(seconds: 30));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect([
          for (final p in rig.patches(wi263Sourdough))
            if (p['title'] == wi263NewTitle) p,
        ], isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed then the server unreachable then Back sends nothing and shows Needs a connection',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.goOffline(tester);

        await _back(tester);
        await rig.advance(tester);

        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(rig.writeError(tester), 'Could not rename note: $wi263Offline');
        expect(rig.queued(wi263Sourdough), isNull);
      },
      variant: _ios,
    );
  });
}
