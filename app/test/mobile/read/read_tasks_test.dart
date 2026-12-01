// WI #260 (B3) AC6 (Spec #248 Req 33; D13): a task checkbox toggles that
// task in the editor controller's current text (unsent text included)
// with `toggleTask`, then `onContentChanged` and `flushPendingSave`: one
// save with the note's version, or the durable queue while the server
// can't be reached. Two taps in one frame make one toggle.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_conflict_rig.dart' show Wi264Store;
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  group('AC6 task toggle', () {
    testWidgets(
      'tapping a task checkbox sends one update with the expected version',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(rig.saves(readNoteId), isEmpty);

        await tapShown(tester, find.byKey(readTaskKey(5)));

        final expected = readNoteBody.replaceFirst(
          '- [ ] Order more rye flour',
          '- [x] Order more rye flour',
        );
        final saves = rig.saves(readNoteId);
        expect(saves, hasLength(1), reason: 'flushed at once, one update');
        final body = rig.body(saves.single);
        expect(body['expected_version'], readNoteVersion);
        expect(body['content_md'], expected);
        expect(rig.contentMd, expected);
        expect(
          shown(find.byKey(readTaskKey(5))),
          findsOneWidget,
          reason: 'still in the read view',
        );
      },
      variant: _ios,
    );

    testWidgets('tapping a done task unchecks it', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);

      await tapShown(tester, find.byKey(readTaskKey(6)));

      final saves = rig.saves(readNoteId);
      expect(saves, hasLength(1));
      expect(
        rig.body(saves.single)['content_md'],
        readNoteBody.replaceFirst(
          '- [x] Label the jar with the feed time',
          '- [ ] Label the jar with the feed time',
        ),
      );
    }, variant: _ios);

    testWidgets(
      'a task toggle applies to the current text with unsent edits included',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final unsent = readNoteBody.replaceFirst(
          'Keep it at 24°C until it peaks.',
          'Keep it near the oven tonight.',
        );
        rig.shell.typeUnsaved(unsent);
        await settleMobile(tester);
        expect(rig.saves(readNoteId), isEmpty, reason: 'unsent');

        await tapShown(tester, find.byKey(readTaskKey(5)));

        final expected = unsent.replaceFirst(
          '- [ ] Order more rye flour',
          '- [x] Order more rye flour',
        );
        final saves = rig.saves(readNoteId);
        expect(saves, hasLength(1));
        expect(rig.body(saves.single)['content_md'], expected);
        expect(rig.body(saves.single)['expected_version'], readNoteVersion);
        expect(rig.contentMd, expected);
        expect(
          shownRichTextContaining('Keep it near the oven tonight.'),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('while unreachable a task toggle goes to the durable queue', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      rig.server.failure = FakeServerFailure.refused;

      await tapShown(tester, find.byKey(readTaskKey(5)));

      final expected = readNoteBody.replaceFirst(
        '- [ ] Order more rye flour',
        '- [x] Order more rye flour',
      );
      final queued = rig
          .read(pendingSaveQueueProvider.notifier)
          .entryFor(mobileHomeRef, readNoteId);
      expect(queued, isNotNull, reason: 'the toggle is queued');
      expect(queued!.save.text, expected);
      expect(queued.save.baseVersion, readNoteVersion);
      expect(rig.contentMd, expected);
    }, variant: _ios);

    testWidgets('two taps on a checkbox in one frame make one toggle', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      final box = shown(find.byKey(readTaskKey(5)));
      expect(box, findsOneWidget);

      await tester.tap(box);
      await tester.tap(box);
      await tester.pump();
      await settleMobile(tester);

      expect(rig.contentMd, contains('- [x] Order more rye flour'));
      expect(rig.saves(readNoteId), hasLength(1));

      // The guard lets a later tap through: it toggles back.
      await tapShown(tester, find.byKey(readTaskKey(5)));
      expect(rig.contentMd, contains('- [ ] Order more rye flour'));
      expect(rig.saves(readNoteId), hasLength(2));
      expect(rig.body(rig.saves(readNoteId).last)['content_md'], readNoteBody);
      expect(
        rig.body(rig.saves(readNoteId).last)['expected_version'],
        8,
        reason: 'on the version the first save stored',
      );
    }, variant: _ios);
  });

  group('AC6 task toggle meets a version conflict', () {
    /// The read rig with the topic note held by a versioned store (version
    /// 7) in front of its server, so a save can conflict.
    Future<(ReadRig, Wi264Store)> pumpStored(WidgetTester tester) async {
      final rig = await pumpMobileRead(tester);
      final store = Wi264Store(rig.server, () => readNow.millisecondsSinceEpoch)
        ..put(
          readNoteId,
          title: readNoteTitle,
          body: readNoteBody,
          role: 'topic',
          version: readNoteVersion,
        );
      rig.shell.mobile.router.servers.insert(0, store);
      return (rig, store);
    }

    const open = '- [ ] Order more rye flour';
    const done = '- [x] Order more rye flour';

    testWidgets(
      'a task toggle that conflicts with a change elsewhere merges and saves again',
      (tester) async {
        final (rig, store) = await pumpStored(tester);
        await rig.openNote(tester, readNoteId);
        final serverBody = readNoteBody.replaceFirst(
          'Keep it at 24°C until it peaks.',
          'Keep it near the oven tonight.',
        );
        store.editElsewhere(readNoteId, serverBody);

        await tapShown(tester, find.byKey(readTaskKey(5)));

        final merged = serverBody.replaceFirst(open, done);
        final patches = store.patches(readNoteId);
        expect(patches, hasLength(2), reason: 'the conflicted save, the merge');
        expect(patches[0]['expected_version'], readNoteVersion);
        expect(patches[0]['content_md'], readNoteBody.replaceFirst(open, done));
        expect(patches[1]['expected_version'], readNoteVersion + 1);
        expect(patches[1]['content_md'], merged);
        expect(store.notes[readNoteId]!.body, merged);
        expect(rig.contentMd, merged);
        expect(
          rig.read(editorControllerProvider).status,
          isNot(SaveStatus.conflict),
        );
        expect(
          shownRichTextContaining('Keep it near the oven tonight.'),
          findsOneWidget,
          reason: 'the read view shows the merged text',
        );
        expect(find.textContaining('Keep it at 24'), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a task toggle on a line changed elsewhere stays conflicted and the view shows the local text',
      (tester) async {
        final (rig, store) = await pumpStored(tester);
        await rig.openNote(tester, readNoteId);
        final serverBody = readNoteBody.replaceFirst(
          open,
          '- [ ] Order more rye flour and salt',
        );
        store.editElsewhere(readNoteId, serverBody);

        await tapShown(tester, find.byKey(readTaskKey(5)));

        final local = readNoteBody.replaceFirst(open, done);
        expect(
          store.patches(readNoteId),
          hasLength(1),
          reason: 'nothing merges and no second save is sent',
        );
        expect(rig.read(editorControllerProvider).status, SaveStatus.conflict);
        expect(rig.contentMd, local);
        expect(store.notes[readNoteId]!.body, serverBody, reason: 'not stored');
        expect(
          shownRichTextContaining('Order more rye flour'),
          findsOneWidget,
          reason: 'the read view shows the local text while conflicted',
        );
        expect(find.textContaining('and salt'), findsNothing);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );
  });
}
