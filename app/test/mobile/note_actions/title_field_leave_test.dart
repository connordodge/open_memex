// WI #263 (B6, Spec #248 Req 44, 44a; pack 263; review r2 F1): a title typed
// in the editor and not renamed to yet when the person leaves the note
// (Back before the save debounce ran out, an iPad switch to another note, a
// vault switch) still renames the note it was typed for. The leaving flushes
// the note's text first, so the rename goes after that save, on the server's
// copy (its version and text), and a left note whose save did not land is
// not renamed. A rename never goes through the queue.
import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart'
    show saveDebounce;
import 'package:open_memex_app/src/mobile/note/note_actions.dart'
    show mobileRenameNote;
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/topic_actions.dart'
    show saveFirstFailedMessage;
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show mobileNavBackKey, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _typedBody = 'Feed it at ten.\nKeep the jar warm.\n';

/// "Sourdough starter" open in the editor from the Notes list.
Future<NoteActionsRig> _wi263Editing(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
}) async {
  final rig = await pumpNoteActions(tester, size: size);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.tapEdit(tester);
  expect(rig.titleField, findsOneWidget);
  return rig;
}

/// Types [title] into the editor's title field.
Future<void> _typeTitle(
  WidgetTester tester,
  NoteActionsRig rig,
  String title,
) async {
  await tester.enterText(rig.titleField, title);
  await tester.pump();
}

/// Taps the nav bar's Back.
Future<void> _back(WidgetTester tester) =>
    tapShown(tester, find.byKey(mobileNavBackKey));

void main() {
  holdFontFetches();

  group('F1 a title typed then left before the debounce', () {
    testWidgets(
      'a title typed then Back before the debounce renames the note once',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(
          tester,
          saveDebounce - const Duration(milliseconds: 100),
        );
        expect(rig.patches(wi263Sourdough), isEmpty, reason: 'still typing');

        await _back(tester);
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(1), reason: 'one rename, no second send');
        expect(patches.single['title'], wi263NewTitle);
        expect(patches.single['no_rename_links'], isNot(true));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(
          rig.server.notes[wi263Sourdough]!.body,
          wi263SourdoughBody,
          reason: 'the text is the one the server held',
        );
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.queued(wi263Sourdough), isNull, reason: 'never queued');
      },
      variant: _ios,
    );

    testWidgets(
      'a title and a body typed then Back rename after the flushed save and keep the body',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.type(tester, _typedBody);
        await _typeTitle(tester, rig, wi263NewTitle);
        expect(rig.patches(wi263Sourdough), isEmpty, reason: 'nothing sent');

        await _back(tester);
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(2), reason: 'the flushed save, the rename');
        expect(
          patches[0]['title'],
          isNot(wi263NewTitle),
          reason: 'the save goes first and does not rename',
        );
        expect(patches[0]['content_md'], _typedBody);
        expect(patches[0]['expected_version'], wi263SourdoughVersion);
        expect(patches[1]['title'], wi263NewTitle);
        expect(
          patches[1]['expected_version'],
          wi263SourdoughVersion + 1,
          reason: 'on the version the flushed save left',
        );
        expect(patches[1]['content_md'], _typedBody, reason: 'keeps the body');
        final note = rig.server.notes[wi263Sourdough]!;
        expect(note.title, wi263NewTitle);
        expect(note.body, _typedBody);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.queued(wi263Sourdough), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'renaming a note the editor no longer holds while its save is still queued sends nothing and says the save failed first',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.type(tester, _typedBody);
        await rig.goOffline(tester);
        await rig.advance(tester);
        expect(rig.queued(wi263Sourdough), isNotNull, reason: 'text queued');
        await _back(tester);
        await settleMobile(tester);
        expect(rig.activeNoteId, isNot(wi263Sourdough), reason: 'left');
        final mark = rig.server.requests.length;
        // The status reads connected again before the queued save went.
        rig.container
                .read(hostedConnectionStatusProvider(fakeServerId).notifier)
                .state =
            HostedConnectionStatus.connected;

        final error = mobileRenameNote(
          rig.container,
          wi263Sourdough,
          wi263NewTitle,
        );
        await settleMobile(tester);

        expect(await error, saveFirstFailedMessage);
        // The queue's own retry of the text may go; the rename must not.
        expect(
          [
            for (final p in rig.patches(wi263Sourdough))
              if (p['title'] == wi263NewTitle) p,
          ],
          isEmpty,
          reason: 'nothing renamed',
        );
        expect(
          rig.server.requests
              .skip(mark)
              .where(
                (r) => r.method == 'GET' && r.url.path.endsWith(wi263Sourdough),
              ),
          isEmpty,
          reason: 'the server copy is not read for a rename that cannot go',
        );
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(rig.queued(wi263Sourdough), isNotNull, reason: 'text kept');
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed while a rename is in flight then Back renames again after the first ends',
      (tester) async {
        final rig = await _wi263Editing(tester);
        final gate = rig.server.holdUpdates = Completer<void>();
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);
        expect(rig.patches(wi263Sourdough), hasLength(1), reason: 'in flight');

        await _typeTitle(tester, rig, '$wi263NewTitle two');
        await _back(tester);
        await rig.advance(tester);
        expect(
          rig.patches(wi263Sourdough),
          hasLength(1),
          reason: 'one at a time',
        );

        gate.complete();
        rig.server.holdUpdates = null;
        await settleMobile(tester);
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(2));
        expect(patches[0]['title'], wi263NewTitle);
        expect(patches[1]['title'], '$wi263NewTitle two');
        expect(patches[1]['expected_version'], wi263SourdoughVersion + 1);
        expect(rig.server.notes[wi263Sourdough]!.title, '$wi263NewTitle two');
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed then Back with a rename to the same title in flight sends no second rename',
      (tester) async {
        final rig = await _wi263Editing(tester);
        final gate = rig.server.holdUpdates = Completer<void>();
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);
        expect(rig.patches(wi263Sourdough), hasLength(1), reason: 'in flight');

        await _back(tester);
        gate.complete();
        rig.server.holdUpdates = null;
        await settleMobile(tester);
        await rig.advance(tester);

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed then cleared to the old title then Back sends nothing',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        await _typeTitle(tester, rig, wi263SourdoughTitle);

        await _back(tester);
        await rig.advance(tester);

        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
      },
      variant: _ios,
    );

    testWidgets('an empty title typed then Back renames nothing', (
      tester,
    ) async {
      final rig = await _wi263Editing(tester);
      await _typeTitle(tester, rig, '   ');

      await _back(tester);
      await rig.advance(tester);

      expect(rig.patches(wi263Sourdough), isEmpty);
      expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
      expect(find.byKey(wi263WriteErrorKey), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a title typed then another vault opened then Back sends nothing',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        final mark = rig.server.requests.length;

        rig.container.read(currentVaultProvider.notifier).state =
            const HostedVaultRef(fakeServerId, 'recipes');
        await rig.advance(tester);

        expect(
          [
            for (final r in rig.server.requests.skip(mark))
              if (r.method != 'GET') '${r.method} ${r.url.path}',
          ],
          isEmpty,
          reason: 'no write into either vault',
        );
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'on an iPad a title typed then another note opened renames the first note and not the second',
      (tester) async {
        final rig = await _wi263Editing(tester, size: MobileSize.iPad);
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(
          tester,
          saveDebounce - const Duration(milliseconds: 100),
        );
        expect(rig.patches(wi263Sourdough), isEmpty, reason: 'still typing');

        await tapShown(tester, find.byKey(wi263NotesRowKey(wi263Bread)));
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(1));
        expect(patches.single['title'], wi263NewTitle);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(
          rig.patches(wi263Bread),
          isEmpty,
          reason: 'the second note is not renamed',
        );
        expect(rig.server.notes[wi263Bread]!.title, wi263BreadTitle);
        expect(rig.activeNoteId, isNot(wi263Sourdough));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );
  });
}
