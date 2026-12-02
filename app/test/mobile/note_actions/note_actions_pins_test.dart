// WI #263 (B6, Spec #248 Req 43, 44, 44a, 44b; pack 263): the contracts of
// the note actions that the AC tests of the other files leave open. The
// editor's title field is read only while the server is unreachable; a
// second create sends nothing, and neither does a create while offline; a
// rename keeps the text typed while it is in flight and stops when the
// save before it fails; a delete drops the note's queue entry; a refused
// write's text loses only the leading "<operation> failed: " label; a
// deleted check that cannot read the note shows no notice; the deleted
// notes are per vault.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_actions.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileAddPhotoProvider, mobilePhotoStripSlotProvider;
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart'
    show MobileTab;
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/topic_actions.dart'
    show saveFirstFailedMessage;
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart' show wi261KeyboardHeight;
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _typed = 'Feed it at ten.\nKeep the jar warm.\n';

/// "Sourdough starter" open in the editor from the Notes list.
Future<NoteActionsRig> _wi263Editing(
  WidgetTester tester, {
  void Function(Wi263Server server)? setup,
}) async {
  final rig = await pumpNoteActions(tester, setup: setup);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.tapEdit(tester);
  expect(rig.field, findsOneWidget);
  return rig;
}

/// The Rename alert's field.
Finder _renameField() => find.descendant(
  of: shown(find.byKey(wi263RenameFieldKey)),
  matching: find.byType(EditableText),
  matchRoot: true,
);

/// The editor title field's `readOnly`.
bool _titleReadOnly(WidgetTester tester, NoteActionsRig rig) =>
    tester.widget<EditableText>(rig.titleField).readOnly;

void main() {
  holdFontFetches();

  group('AC12 offline pins', () {
    testWidgets(
      'the editor title field is read only while the server is unreachable and editable again once it answers',
      (tester) async {
        final rig = await _wi263Editing(tester);
        expect(_titleReadOnly(tester, rig), isFalse, reason: 'online');

        await rig.goOffline(tester);
        expect(_titleReadOnly(tester, rig), isTrue, reason: 'offline');
        final before = rig.patches(wi263Sourdough).length;
        await tester.enterText(rig.titleField, wi263NewTitle);
        await tester.pump();
        await rig.advance(tester);
        expect(rig.editorState.title, wi263SourdoughTitle, reason: 'no rename');
        expect(rig.patches(wi263Sourdough), hasLength(before));

        await rig.goOnline(tester);
        expect(_titleReadOnly(tester, rig), isFalse, reason: 'online again');
      },
      variant: _ios,
    );

    testWidgets(
      'a create while the server is unreachable sends nothing and a create once it answers goes',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        final context = tester.element(shown(find.byKey(wi263ReadViewKey)));
        await rig.goOffline(tester);

        final refused = await mobileCreateNote(
          context,
          wi263NewTitle,
          fromList: false,
        );

        expect(refused, isFalse);
        expect(rig.creates, isEmpty);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.state.visibleNoteId, wi263Sourdough);

        await rig.goOnline(tester);
        final created = await mobileCreateNote(
          context,
          wi263NewTitle,
          fromList: false,
        );
        await settleMobile(tester);

        expect(created, isTrue);
        expect(rig.creates, hasLength(1));
        expect(rig.creates.single['title'], wi263NewTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'writes are blocked only while the open hosted vault is unreachable',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        expect(rig.read(mobileWritesBlockedProvider), isNull);

        await rig.goOffline(tester);
        expect(rig.read(mobileWritesBlockedProvider), wi263Offline);

        await rig.goOnline(tester);
        expect(rig.read(mobileWritesBlockedProvider), isNull);

        final local = ProviderContainer();
        addTearDown(local.dispose);
        local.read(currentVaultProvider.notifier).state = const LocalVaultRef(
          '/a',
        );
        expect(local.read(mobileWritesBlockedProvider), isNull);
      },
      variant: _ios,
    );
  });

  group('AC11 one create', () {
    testWidgets('two creates in one frame send one addNote', (tester) async {
      final rig = await pumpNoteActions(tester);
      await rig.openFromNotes(tester, wi263Sourdough);
      final context = tester.element(shown(find.byKey(wi263ReadViewKey)));

      final first = mobileCreateNote(context, wi263NewTitle, fromList: false);
      final second = mobileCreateNote(context, wi263NewTitle, fromList: false);
      await settleMobile(tester);

      expect(await first, isTrue);
      expect(await second, isFalse);
      expect(rig.creates, hasLength(1));
      expect(rig.server.notes.length, 5, reason: 'one note was added');
    }, variant: _ios);
  });

  group('AC7 rename pins', () {
    testWidgets(
      'text typed while a rename is in flight stays and is saved on the renamed version',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.openMenu(tester);
        await tapShown(tester, find.text('Rename'));
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();
        final gate = rig.server.holdUpdates = Completer<void>();

        await tapShown(tester, find.text('Rename'));
        expect(rig.patches(wi263Sourdough), hasLength(1), reason: 'in flight');
        rig.container
            .read(editorControllerProvider.notifier)
            .onContentChanged(_typed);
        gate.complete();
        rig.server.holdUpdates = null;
        await settleMobile(tester);

        expect(rig.editorState.title, wi263NewTitle);
        expect(rig.editorState.contentMd, _typed, reason: 'typed text kept');
        expect(rig.editorState.lastSavedVersion, wi263SourdoughVersion + 1);

        await rig.advance(tester);
        final saved = rig.patches(wi263Sourdough).last;
        expect(saved['content_md'], _typed);
        expect(saved['expected_version'], wi263SourdoughVersion + 1);
        expect(rig.server.notes[wi263Sourdough]!.body, _typed);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'a rename after typing saves the text first then renames on the saved version',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.type(tester, _typed);
        await rig.openMenu(tester);
        await tapShown(tester, find.text('Rename'));
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(2));
        expect(patches[0]['content_md'], _typed);
        expect(patches[0]['title'], wi263SourdoughTitle);
        expect(patches[0]['expected_version'], wi263SourdoughVersion);
        expect(patches[1]['title'], wi263NewTitle);
        expect(patches[1]['content_md'], _typed);
        expect(patches[1]['expected_version'], wi263SourdoughVersion + 1);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(rig.server.notes[wi263Sourdough]!.body, _typed);
        expect(rig.editorState.title, wi263NewTitle);
        expect(rig.editorState.contentMd, _typed);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC10 refusal pins', () {
    testWidgets(
      'a rename whose save before it fails shows the save first message and sends no rename',
      (tester) async {
        final rig = await _wi263Editing(
          tester,
          setup: (server) => server.refuseUpdate = (
            status: 400,
            code: 'invalid_argument',
            message: 'content refused',
          ),
        );
        await rig.type(tester, _typed);
        await rig.openMenu(tester);
        await tapShown(tester, find.text('Rename'));
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        expect(
          rig.writeError(tester),
          'Could not rename note: $saveFirstFailedMessage',
        );
        expect(
          rig.patches(wi263Sourdough),
          hasLength(1),
          reason: 'only the save before it went; no rename',
        );
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
      },
      variant: _ios,
    );

    test('a refused write text loses only the leading operation label', () {
      expect(
        mobileServerText('delete failed: note x not found'),
        'note x not found',
      );
      expect(
        mobileServerText('update failed: title is empty'),
        'title is empty',
      );
      expect(
        mobileServerText('Rename note failed: stale'),
        'stale',
        reason: 'a label may hold spaces and capitals',
      );
      expect(mobileServerText('add_note failed: dup'), 'dup', reason: '_');
      expect(mobileServerText('add-note failed: dup'), 'dup', reason: '-');
      expect(
        mobileServerText('title failed: not: allowed'),
        'not: allowed',
        reason: 'only the first label goes',
      );
      expect(
        mobileServerText('a: b failed: c'),
        'a: b failed: c',
        reason: 'a colon is not a label',
      );
      expect(
        mobileServerText('note changed since version 7'),
        'note changed since version 7',
        reason: 'no label',
      );
      expect(
        mobileServerText('the save failed: disk full'),
        'disk full',
        reason: 'words before failed are the label',
      );
      expect(
        mobileServerText('1 failed: x'),
        '1 failed: x',
        reason: 'a label starts with a letter',
      );
      expect(
        mobileServerText('see: an update failed: x'),
        'see: an update failed: x',
        reason: 'the label is at the very start',
      );
      expect(mobileServerText('failed: x'), 'failed: x');
      expect(mobileServerText(''), '');
    });
  });

  group('AC9 delete pins', () {
    testWidgets('Delete removes the note queue entry', (tester) async {
      final rig = await pumpNoteActions(tester);
      await rig.openFromNotes(tester, wi263Sourdough);
      final queue = rig.container.read(pendingSaveQueueProvider.notifier);
      queue.put(
        vault: mobileHomeRef,
        noteId: wi263Sourdough,
        title: wi263SourdoughTitle,
        text: _typed,
        baseVersion: wi263SourdoughVersion,
        now: rig.clock.now(),
        serverName: wi263ServerName,
      );
      queue.hold(
        mobileHomeRef,
        wi263Sourdough,
        SaveStatus.error,
        'held for the test',
      );
      expect(rig.queued(wi263Sourdough), isNotNull);

      await rig.menu(tester, 'Delete…');
      await tapShown(tester, find.text('Delete'));

      expect(rig.deletes(wi263Sourdough), hasLength(1));
      expect(rig.queued(wi263Sourdough), isNull, reason: 'entry removed');
      expect(rig.server.notes.containsKey(wi263Sourdough), isFalse);
    }, variant: _ios);
  });

  group('AC9 a delete the server did', () {
    testWidgets(
      'a delete whose read after the write fails still closes the note and drops its queue entry',
      (tester) async {
        final rig = await _wi263Editing(tester);
        rig.server.dropReadAfterDelete = true;
        final queue = rig.container.read(pendingSaveQueueProvider.notifier);
        queue.put(
          vault: mobileHomeRef,
          noteId: wi263Sourdough,
          title: wi263SourdoughTitle,
          text: _typed,
          baseVersion: wi263SourdoughVersion,
          now: rig.clock.now(),
          serverName: wi263ServerName,
        );
        queue.hold(
          mobileHomeRef,
          wi263Sourdough,
          SaveStatus.error,
          'held for the test',
        );
        final revision = rig.read(vaultRevisionProvider);

        await rig.menu(tester, 'Delete…');
        await tapShown(tester, find.text('Delete'));

        expect(rig.deletes(wi263Sourdough), hasLength(1));
        expect(rig.server.notes.containsKey(wi263Sourdough), isFalse);
        expect(
          find.byKey(wi263WriteErrorKey),
          findsNothing,
          reason: 'the note is gone: nothing failed',
        );
        expect(rig.state.visibleNoteId, isNot(wi263Sourdough));
        expect(rig.state.stackOf(MobileTab.notes), isEmpty);
        expect(rig.field, findsNothing);
        expect(rig.queued(wi263Sourdough), isNull, reason: 'entry removed');
        expect(
          rig.read(vaultRevisionProvider),
          greaterThan(revision),
          reason: 'the lists reload',
        );
        expect(rig.deletes(wi263Sourdough), hasLength(1), reason: 'once');
      },
      variant: _ios,
    );
  });

  group('AC13 a deleted note takes no photo', () {
    testWidgets(
      'while the deleted notice shows the photo strip is hidden and add photo does nothing',
      (tester) async {
        final added = <String>[];
        const stripKey = Key('wi263-photo-strip');
        const photoKey = Key('mobile-accessory-photo');
        final rig = await pumpNoteActions(
          tester,
          overrides: [
            mobilePhotoStripSlotProvider.overrideWithValue(
              (vault, noteId) => const ColoredBox(
                key: stripKey,
                color: Color(0xFF123456),
                child: SizedBox(height: 40, width: double.infinity),
              ),
            ),
            mobileAddPhotoProvider.overrideWithValue(
              (noteId, controller) => added.add(noteId),
            ),
          ],
        );
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.tapEdit(tester);
        tester.view.viewInsets = const FakeViewPadding(
          bottom: wi261KeyboardHeight,
        );
        addTearDown(tester.view.resetViewInsets);
        await settleMobile(tester);
        expect(shown(find.byKey(stripKey)), findsOneWidget, reason: 'strip');
        // TEST-CHANGE (#298): with the fallback test font "Done" is 96 wide
        // and the scrolled eight-button bar puts Add photo under it; scroll
        // it into view (the shipped fonts fit all eight, #298 AC7).
        await tester.ensureVisible(find.byKey(photoKey));
        await tester.pump();
        await tapShown(tester, find.byKey(photoKey));
        expect(added, [wi263Sourdough], reason: 'add photo works');

        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.type(tester, _typed);
        await rig.advance(tester);
        expect(shown(find.byKey(wi263DeletedBannerKey)), findsOneWidget);

        expect(find.byKey(stripKey), findsNothing, reason: 'strip hidden');
        await tester.ensureVisible(find.byKey(photoKey));
        await tester.pump();
        expect(shown(find.byKey(photoKey)), findsOneWidget);
        await tapShown(tester, find.byKey(photoKey));
        expect(added, [wi263Sourdough], reason: 'no second photo');
      },
      variant: _ios,
    );
  });

  group('AC13 deleted notice pins', () {
    testWidgets(
      'a check that cannot read the note shows no deleted notice and a later check reads again',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.goOffline(tester);

        rig.container.read(vaultRevisionProvider.notifier).state++;
        await settleMobile(tester);
        expect(find.byKey(wi263DeletedBannerKey), findsNothing);
        expect(rig.read(mobileNoteDeletedProvider(wi263Sourdough)), isFalse);

        await rig.goOnline(tester);
        rig.server.deleteElsewhere(wi263Sourdough);
        rig.container.read(vaultRevisionProvider.notifier).state++;
        await settleMobile(tester);

        expect(shown(find.byKey(wi263DeletedBannerKey)), findsOneWidget);
        expect(rig.read(mobileNoteDeletedProvider(wi263Sourdough)), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'while the note still exists on the server a revision bump shows no notice',
      (tester) async {
        final rig = await _wi263Editing(tester);

        rig.container.read(vaultRevisionProvider.notifier).state++;
        await settleMobile(tester);

        expect(find.byKey(wi263DeletedBannerKey), findsNothing);
        expect(rig.read(mobileDeletedNotesProvider), isEmpty);
        expect(_titleReadOnly(tester, rig), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'the deleted notice makes the title field read only and Close shows the list again',
      (tester) async {
        final rig = await _wi263Editing(tester);
        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.backgroundAndResume(tester);
        expect(shown(find.byKey(wi263DeletedBannerKey)), findsOneWidget);

        expect(_titleReadOnly(tester, rig), isTrue);
        await tapShown(tester, find.byKey(wi263DeletedCloseKey));

        expect(
          rig.read(mobileNoteDeletedProvider(wi263Sourdough)),
          isFalse,
          reason: 'the notice is dismissed with the note',
        );
        expect(find.byKey(wi263DeletedBannerKey), findsNothing);
      },
      variant: _ios,
    );

    test('the deleted notes are per vault', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(currentVaultProvider.notifier).state = const LocalVaultRef('/a');
      c.read(mobileDeletedNotesProvider.notifier).state = {'n1', 'n2'};
      expect(c.read(mobileNoteDeletedProvider('n1')), isTrue);
      expect(c.read(mobileNoteDeletedProvider('n2')), isTrue);
      expect(c.read(mobileNoteDeletedProvider('n3')), isFalse);

      c.read(currentVaultProvider.notifier).state = const LocalVaultRef('/b');

      expect(c.read(mobileDeletedNotesProvider), isEmpty);
      expect(c.read(mobileNoteDeletedProvider('n1')), isFalse);
    });
  });

  group('AC4 the iPad More button', () {
    testWidgets(
      'on an iPad the top bar More lists Edit Rename and Delete and Rename works',
      (tester) async {
        final rig = await pumpNoteActions(tester, size: MobileSize.iPad);
        await rig.openFromNotes(tester, wi263Sourdough);

        await rig.openMenu(tester);
        for (final label in ['Edit', 'Rename', 'Delete…']) {
          expect(shown(find.text(label)), findsOneWidget, reason: label);
        }
        await tapShown(tester, find.text('Rename'));

        expect(shown(find.text('Rename note')), findsOneWidget);
        expect(
          tester.widget<EditableText>(_renameField()).controller.text,
          wi263SourdoughTitle,
        );
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();
        await tapShown(tester, find.text('Rename'));

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      },
      variant: _ios,
    );
  });
}
