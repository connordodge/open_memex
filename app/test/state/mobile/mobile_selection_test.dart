// WI #258 (B1, D8, Spec #248 Req 22, 25, 41, TD "Editor on mobile"):
// `MobileSelection` keeps one push stack per tab, is the mobile writer of
// `selectedNoteIdProvider`, flushes the editor's pending save before the
// visible note changes (a tab switch, a push, a pop) and loads only the
// note that becomes visible. A vault open resets the stacks and selects
// Today. Driven through its public API over a bare mobile container with
// the vault `mobileVaultName` open on the fake server "nas".
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

/// A bare mobile container with `mobileVaultName` open, the one editor controller
/// counting into a [ShellSlotLog].
class _Wi258Unit {
  _Wi258Unit(this.mobile, this.log);

  final MobileRig mobile;
  final ShellSlotLog log;

  ShellRig get rig => ShellRig(mobile, log);
  MobileSelection get selection =>
      mobile.read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => mobile.read(mobileSelectionProvider);
  String? get selected => mobile.read(selectedNoteIdProvider);
  String get editorTitle => mobile.read(editorControllerProvider).title;
}

Future<_Wi258Unit> _wi258Open() async {
  final log = ShellSlotLog();
  final server = mobileServer();
  final mobile = await mobileContainer(
    servers: [server],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => CountingEditorController(ref, log),
      ),
    ],
  );
  await mobile.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
  expect(mobile.read(currentVaultProvider), mobileHomeRef);
  return _Wi258Unit(mobile, log);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AC2 one push stack per tab', () {
    test('open pushes the note on the selected tab and makes it the visible and selected note', () async {
      final u = await _wi258Open();

      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteA);

      expect(u.state.tab, MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteA);
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);
      expect(u.log.loads.last, shellNoteA);
    });

    test('each tab keeps its own stack when switching tabs and back', () async {
      final u = await _wi258Open();

      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);

      await u.selection.selectTab(MobileTab.days);
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, shellNoteB);
      expect(u.selected, shellNoteB);
      expect(u.editorTitle, shellNoteBTitle);

      await u.selection.selectTab(MobileTab.topics);
      expect(u.state.tab, MobileTab.topics);
      expect(u.state.visibleNoteId, isNull, reason: 'Topics shows its root');

      await u.selection.selectTab(MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteC);
      expect(u.selected, shellNoteC);
      expect(u.editorTitle, shellNoteCTitle);
    });

    test('pop removes only the top of the selected tab stack and reveals the note below', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      await u.selection.selectTab(MobileTab.days);

      await u.selection.pop();
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, shellNoteA);
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);

      await u.selection.selectTab(MobileTab.notes);
      expect(
        u.state.visibleNoteId,
        shellNoteC,
        reason: 'the pop in Days left the Notes stack alone',
      );

      await u.selection.selectTab(MobileTab.days);
      await u.selection.pop();
      expect(u.state.visibleNoteId, isNull, reason: 'Days is at its root');

      // A pop at the root changes nothing.
      await u.selection.pop();
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, isNull);
      await u.selection.selectTab(MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteC);
    });
  });

  group('AC7 flush before the next note loads', () {
    test(
      'switching tab flushes the pending save before the next note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteB);
        u.rig.serveSave(shellNoteB);
        u.rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.selectTab(MobileTab.days);

        final save = u.rig.saveIndex(shellNoteB, from: mark);
        final get = u.rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the switch sent the pending save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteATitle);
      },
    );

    test(
      'pushing a note flushes the pending save before the pushed note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        u.rig.serveSave(shellNoteA);
        u.rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.open(shellNoteB);

        final save = u.rig.saveIndex(shellNoteA, from: mark);
        final get = u.rig.getIndex(shellNoteB, from: mark);
        expect(save, isNot(-1), reason: 'the push sent the pending save');
        expect(get, isNot(-1), reason: 'the pushed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteBTitle);
      },
    );

    test(
      'popping flushes the pending save before the revealed note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        await u.selection.open(shellNoteB);
        u.rig.serveSave(shellNoteB);
        u.rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.pop();

        final save = u.rig.saveIndex(shellNoteB, from: mark);
        final get = u.rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the pop sent the pending save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteATitle);
      },
    );

    test('a switch with nothing typed sends no save', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteA);
      final mark = u.rig.requests.length;

      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.days);

      expect(
        u.rig.requests.skip(mark).where((r) => r.method == 'PATCH'),
        isEmpty,
      );
      expect(u.rig.getIndex(shellNoteB, from: mark), isNot(-1));
    });
  });

  group('AC8 only the visible note loads', () {
    test('notes lower in a stack make no GET when another tab is switched to and back', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      await u.selection.selectTab(MobileTab.topics);
      await u.selection.selectTab(MobileTab.days);

      expect(u.state.visibleNoteId, shellNoteB);
      expect(u.editorTitle, shellNoteBTitle);
      expect(
        u.rig.noteGets(shellNoteA),
        1,
        reason: 'A loaded once, when it was the top of Days',
      );
      expect(
        u.log.loads.where((id) => id == shellNoteA),
        hasLength(1),
        reason: 'A never loaded again while B covered it',
      );
    });

    test(
      'selecting a tab at its root or a hidden stack makes no note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteB);
        final gets = u.rig.noteGets(shellNoteA) + u.rig.noteGets(shellNoteB);
        expect(gets, 2, reason: 'A and B each loaded when opened');

        await u.selection.selectTab(MobileTab.topics);
        await u.selection.selectTab(MobileTab.tags);

        expect(
          u.rig.noteGets(shellNoteA) + u.rig.noteGets(shellNoteB),
          gets,
          reason: 'neither A in Days nor B in Notes is visible',
        );
        expect(u.state.visibleNoteId, isNull);
      },
    );
  });

  group('AC1 Today after a vault opens', () {
    test('a vault open resets every stack and selects Today', () async {
      final u = await _wi258Open();
      u.rig.fixture
        ..serveVault('work')
        ..serveFixturesAs('work');
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      expect(u.state.tab, MobileTab.days);

      await u.mobile
          .read(vaultOpenControllerProvider)
          .openVault(const HostedVaultRef(fakeServerId, 'work'));
      expect(
        u.mobile.read(currentVaultProvider),
        const HostedVaultRef(fakeServerId, 'work'),
      );

      expect(u.state.tab, MobileTab.today);
      await u.selection.selectTab(MobileTab.days);
      expect(
        u.state.visibleNoteId,
        isNull,
        reason: 'the Days stack of the old vault is gone',
      );
    });

    test('a vault open forgets the note Today showed', () async {
      final u = await _wi258Open();
      u.rig.fixture
        ..serveVault('work')
        ..serveFixturesAs('work');
      await u.selection.showToday(shellDailyNote);
      expect(u.state.todayNoteId, shellDailyNote);

      await u.mobile
          .read(vaultOpenControllerProvider)
          .openVault(const HostedVaultRef(fakeServerId, 'work'));

      expect(u.state.todayNoteId, isNull);
      expect(u.state.visibleNoteId, isNull);
    });
  });

  group('openFromList replaces the selected tab stack', () {
    test('openFromList leaves exactly one entry on the selected tab and the other tabs alone', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      expect(u.state.stackOf(MobileTab.days), hasLength(2));
      final before = u.state.stackOf(MobileTab.days).last.id;

      await u.selection.openFromList(shellNoteA);

      final days = u.state.stackOf(MobileTab.days);
      expect(days, hasLength(1), reason: 'the stack was replaced, not pushed');
      expect(days.single.noteId, shellNoteA);
      expect(days.single.id, isNot(before), reason: 'a new entry');
      expect(u.state.visibleNoteId, shellNoteA);
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);
      expect(u.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
        shellNoteC,
      ], reason: 'the Notes stack is untouched');
      expect(u.state.tab, MobileTab.days);
    });

    test('openFromList on a root with no stack pushes one entry and picking another row keeps one', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);

      await u.selection.openFromList(shellNoteA);
      await u.selection.openFromList(shellNoteB);

      expect(u.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
        shellNoteB,
      ]);
      expect(u.selected, shellNoteB);
      expect(u.editorTitle, shellNoteBTitle);
    });

    test(
      'openFromList flushes the pending save before the next note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.openFromList(shellNoteA);
        u.rig.serveSave(shellNoteA);
        u.rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.openFromList(shellNoteB);

        final save = u.rig.saveIndex(shellNoteA, from: mark);
        final get = u.rig.getIndex(shellNoteB, from: mark);
        expect(save, isNot(-1), reason: 'the row tap sent the pending save');
        expect(get, isNot(-1), reason: 'the picked note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
      },
    );
  });

  group('the visible note changes only when it changes', () {
    test(
      'pushing the note already visible neither flushes nor reads it again',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        u.rig.serveSave(shellNoteA);
        u.rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = u.rig.requests.length;
        final loads = u.log.loads.length;

        await u.selection.open(shellNoteA);

        expect(
          u.rig.requests.skip(mark).where((r) => r.method == 'PATCH'),
          isEmpty,
          reason: 'the visible note did not change',
        );
        expect(u.rig.noteGets(shellNoteA), 1, reason: 'no second GET');
        expect(u.log.loads, hasLength(loads), reason: 'nothing loaded again');
        expect(u.state.stackOf(MobileTab.notes), hasLength(2));
        expect(
          u.state.top!.title,
          shellNoteATitle,
          reason: 'the reopened entry gets its title from the editor',
        );
        expect(u.selected, shellNoteA);
      },
    );

    test(
      'a load overtaken by a later navigation never reaches the editor',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        u.rig.server.hold();

        final first = u.selection.open(shellNoteA);
        await pumpEventQueue();
        final second = u.selection.open(shellNoteB);
        await pumpEventQueue();
        u.rig.server.release();
        await Future.wait([first, second]);

        expect(u.selected, shellNoteB);
        expect(u.editorTitle, shellNoteBTitle);
        expect(
          u.log.loads.where((id) => id == shellNoteA),
          isEmpty,
          reason: 'the overtaken note A never loaded',
        );
        expect(u.log.loads.last, shellNoteB);
      },
    );
  });

  group('the editor never holds the note left under the next one', () {
    test('while the next note GET is in flight the editor holds no note and typing goes nowhere', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteA);
      final mark = u.rig.requests.length;
      u.rig.server.hold();

      final loading = u.selection.open(shellNoteB);
      await pumpEventQueue();

      final editor = u.mobile.read(editorControllerProvider.notifier);
      expect(editor.activeNoteId, isNull, reason: 'the old note was left');
      expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);
      expect(u.selected, shellNoteB, reason: 'the new screen is selected');
      expect(u.log.loads.last, isNull, reason: 'loadNote(null) before the GET');

      u.rig.typeUnsaved('typed on the next note before it loaded');
      expect(
        u.mobile.read(editorControllerProvider).contentMd,
        isEmpty,
        reason: 'text typed with no note loaded goes nowhere',
      );

      u.rig.server.release();
      await loading;
      expect(u.editorTitle, shellNoteBTitle);
      expect(
        u.mobile.read(editorControllerProvider).contentMd,
        isNot(contains('typed on the next note')),
      );
      expect(
        u.rig.requests.skip(mark).where((r) => r.method == 'PATCH'),
        isEmpty,
        reason: 'nothing was saved into either note',
      );
    });
  });

  group('a failed note read on a hosted vault', () {
    test(
      'an unreachable server shows the last copy of a loaded note again',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        final copy = u.mobile.read(editorControllerProvider).contentMd;
        expect(copy, isNotEmpty);
        await u.selection.selectTab(MobileTab.topics);
        expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);

        u.rig.server.failure = FakeServerFailure.refused;
        await u.selection.selectTab(MobileTab.days);

        expect(u.selected, shellNoteA);
        expect(u.editorTitle, shellNoteATitle);
        expect(
          u.mobile.read(editorControllerProvider).contentMd,
          copy,
          reason: 'the note stays visible while the server is unreachable',
        );
      },
    );

    test(
      'popping back to a loaded note while unreachable shows its last copy',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        final copy = u.mobile.read(editorControllerProvider).contentMd;
        u.rig.server.failure = FakeServerFailure.refused;
        await u.selection.open(shellNoteB);
        expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);

        await u.selection.pop();

        expect(u.selected, shellNoteA);
        expect(u.editorTitle, shellNoteATitle);
        expect(u.mobile.read(editorControllerProvider).contentMd, copy);
      },
    );

    test(
      'an unreachable server shows the queued save of the note when it has one',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        u.rig.typeUnsaved('unsent text typed before the server dropped');
        u.rig.server.failure = FakeServerFailure.refused;
        await u.selection.selectTab(MobileTab.topics);
        await pumpEventQueue();
        final queued = u.mobile
            .read(pendingSaveQueueProvider.notifier)
            .entryFor(mobileHomeRef, shellNoteA);
        expect(queued, isNotNull, reason: 'the failed save was queued');

        await u.selection.selectTab(MobileTab.days);

        expect(u.selected, shellNoteA);
        expect(
          u.mobile.read(editorControllerProvider).contentMd,
          'unsent text typed before the server dropped',
          reason: 'the queued text shows, not a blank note',
        );
      },
    );

    test('a queued save of a note never loaded in this session shows when the read fails', () async {
      final u = await _wi258Open();
      u.mobile
          .read(pendingSaveQueueProvider.notifier)
          .put(
            vault: mobileHomeRef,
            noteId: shellNoteC,
            title: 'Pacing Notes queued',
            text: 'queued text from before the app was quit',
            baseVersion: 1,
            now: DateTime(2026, 10, 18, 9),
            serverName: 'nas',
          );
      await u.selection.selectTab(MobileTab.notes);
      u.rig.server.failure = FakeServerFailure.refused;

      await u.selection.open(shellNoteC);

      expect(u.selected, shellNoteC);
      expect(
        u.mobile.read(editorControllerProvider.notifier).activeNoteId,
        shellNoteC,
      );
      expect(
        u.mobile.read(editorControllerProvider).contentMd,
        'queued text from before the app was quit',
      );
    });

    test(
      'a queued save also shows when the server answers the read with an error',
      () async {
        final u = await _wi258Open();
        u.mobile
            .read(pendingSaveQueueProvider.notifier)
            .put(
              vault: mobileHomeRef,
              noteId: shellNoteC,
              title: 'Pacing Notes queued',
              text: 'queued text from before the app was quit',
              baseVersion: 1,
              now: DateTime(2026, 10, 18, 9),
              serverName: 'nas',
            );
        await u.selection.selectTab(MobileTab.notes);
        u.rig.server.route(
          'GET',
          '/vaults/$mobileVaultName/api/v1/notes/$shellNoteC',
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'boom'},
          },
        );

        await u.selection.open(shellNoteC);

        expect(
          u.mobile.read(editorControllerProvider).contentMd,
          'queued text from before the app was quit',
        );
      },
    );

    test(
      'an unreachable server with no copy and no queued save shows no note',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        u.rig.server.failure = FakeServerFailure.refused;

        await u.selection.open(shellNoteC);

        expect(u.selected, shellNoteC);
        expect(u.state.visibleNoteId, shellNoteC);
        expect(
          u.mobile.read(editorControllerProvider.notifier).activeNoteId,
          isNull,
        );
        expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);
      },
    );

    test('a read the server answers with an error shows no copy even when one exists', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.selectTab(MobileTab.topics);
      u.rig.server.route(
        'GET',
        '/vaults/$mobileVaultName/api/v1/notes/$shellNoteA',
        status: 500,
        json: {
          'error': {'code': 'internal', 'message': 'boom'},
        },
      );

      await u.selection.selectTab(MobileTab.days);

      expect(u.selected, shellNoteA);
      expect(
        u.mobile.read(editorControllerProvider.notifier).activeNoteId,
        isNull,
        reason: 'only an unreachable server falls back to the last copy',
      );
      expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);
    });

    test('a note shown from its last copy is read again when the vault revision bumps', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.selectTab(MobileTab.topics);
      u.rig.server.failure = FakeServerFailure.refused;
      await u.selection.selectTab(MobileTab.days);
      final gets = u.rig.noteGets(shellNoteA);

      u.rig.server.failure = null;
      u.mobile.container.read(vaultRevisionProvider.notifier).state++;
      await pumpEventQueue();

      expect(u.rig.noteGets(shellNoteA), gets + 1, reason: 'read again');
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);

      u.mobile.container.read(vaultRevisionProvider.notifier).state++;
      await pumpEventQueue();
      expect(
        u.rig.noteGets(shellNoteA),
        gets + 1,
        reason: 'the server copy is fresh: a later bump reads nothing',
      );
    });

    test('a note that showed nothing is read when the vault revision bumps and the server answers', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      u.rig.server.failure = FakeServerFailure.refused;
      await u.selection.open(shellNoteC);
      expect(u.mobile.read(editorControllerProvider).contentMd, isEmpty);

      u.rig.server.failure = null;
      u.mobile.container.read(vaultRevisionProvider.notifier).state++;
      await pumpEventQueue();

      expect(u.editorTitle, shellNoteCTitle);
      expect(
        u.mobile.read(editorControllerProvider.notifier).activeNoteId,
        shellNoteC,
      );
      expect(u.selected, shellNoteC);
    });

    test('a failed re-read keeps the note already shown', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.selectTab(MobileTab.topics);
      u.rig.server.failure = FakeServerFailure.refused;
      await u.selection.selectTab(MobileTab.days);
      final copy = u.mobile.read(editorControllerProvider).contentMd;
      final loads = u.log.loads.length;
      final gets = u.rig.noteGets(shellNoteA);

      u.mobile.container.read(vaultRevisionProvider.notifier).state++;
      await pumpEventQueue();

      expect(u.rig.noteGets(shellNoteA), gets + 1, reason: 'it tried again');
      expect(u.mobile.read(editorControllerProvider).contentMd, copy);
      expect(u.editorTitle, shellNoteATitle);
      expect(
        u.log.loads.skip(loads),
        isEmpty,
        reason: 'the shown note was neither blanked nor loaded again',
      );
    });

    test(
      'a revision bump starts no second read while one is in flight',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        await u.selection.selectTab(MobileTab.topics);
        u.rig.server.failure = FakeServerFailure.refused;
        await u.selection.selectTab(MobileTab.days);
        final gets = u.rig.noteGets(shellNoteA);
        u.rig.server.failure = null;
        u.rig.server.hold();

        u.mobile.container.read(vaultRevisionProvider.notifier).state++;
        await pumpEventQueue();
        expect(u.rig.noteGets(shellNoteA), gets + 1);
        u.mobile.container.read(vaultRevisionProvider.notifier).state++;
        await pumpEventQueue();

        expect(
          u.rig.noteGets(shellNoteA),
          gets + 1,
          reason: 'the read in flight is not doubled',
        );
        u.rig.server.release();
        await pumpEventQueue();
        expect(u.editorTitle, shellNoteATitle);
      },
    );

    test('a bump with no visible note reads nothing', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      u.rig.server.failure = FakeServerFailure.refused;
      await u.selection.open(shellNoteC);
      await u.selection.pop();
      u.rig.server.failure = null;
      final gets = u.rig.noteGets(shellNoteC);

      u.mobile.container.read(vaultRevisionProvider.notifier).state++;
      await pumpEventQueue();

      expect(u.rig.noteGets(shellNoteC), gets);
      expect(u.selected, isNull);
    });
  });

  group('Today root note (showToday)', () {
    const virtual = 'virtual-today:2026-10-18';

    test(
      'showToday of a virtual Today id loads it with no GET and selects it',
      () async {
        final u = await _wi258Open();
        final mark = u.rig.requests.length;

        await u.selection.showToday(virtual);

        expect(u.state.todayNoteId, virtual);
        expect(u.state.visibleNoteId, virtual);
        expect(u.selected, virtual);
        expect(u.log.loads.last, virtual);
        expect(
          u.rig.requests
              .skip(mark)
              .where((r) => r.url.path.contains('/notes/')),
          isEmpty,
          reason: 'a virtual Today note is never read',
        );
      },
    );

    test(
      'showToday of a note the editor already holds loads nothing',
      () async {
        final u = await _wi258Open();
        await u.selection.showToday(virtual);
        final daily = await u.mobile
            .read(vaultAccessProvider)!
            .notes
            .getNote(shellDailyNote);
        u.mobile.read(editorControllerProvider.notifier).loadNote(daily);
        final gets = u.rig.noteGets(shellDailyNote);
        final loads = u.log.loads.length;

        await u.selection.showToday(shellDailyNote);

        expect(u.selected, shellDailyNote);
        expect(u.state.visibleNoteId, shellDailyNote);
        expect(u.rig.noteGets(shellDailyNote), gets, reason: 'no GET');
        expect(u.log.loads, hasLength(loads), reason: 'no loadNote');
      },
    );

    test('showToday of a stored note reads it once and a second call reads nothing', () async {
      final u = await _wi258Open();

      await u.selection.showToday(shellDailyNote);
      expect(u.rig.noteGets(shellDailyNote), 1);
      expect(u.selected, shellDailyNote);
      expect(u.editorTitle, isNotEmpty);

      await u.selection.showToday(shellDailyNote);
      expect(u.rig.noteGets(shellDailyNote), 1);
    });

    test(
      'Today note set while another tab shows loads when Today root shows',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        final mark = u.rig.requests.length;

        await u.selection.showToday(shellDailyNote);

        expect(u.state.todayNoteId, shellDailyNote);
        expect(u.state.visibleNoteId, isNull, reason: 'Days root is shown');
        expect(u.selected, isNull);
        expect(u.rig.noteGets(shellDailyNote), 0);
        expect(
          u.rig.requests
              .skip(mark)
              .where((r) => r.url.path.contains('/notes/')),
          isEmpty,
        );

        await u.selection.selectTab(MobileTab.today);

        expect(u.state.visibleNoteId, shellDailyNote);
        expect(u.selected, shellDailyNote);
        expect(u.rig.noteGets(shellDailyNote), 1);
      },
    );

    test(
      'a pushed note covers Today note and popping shows it again',
      () async {
        final u = await _wi258Open();
        await u.selection.showToday(shellDailyNote);
        final dailyTitle = u.editorTitle;

        await u.selection.open(shellNoteA);
        expect(u.state.visibleNoteId, shellNoteA);
        expect(u.selected, shellNoteA);

        await u.selection.pop();
        expect(u.state.visibleNoteId, shellDailyNote);
        expect(u.selected, shellDailyNote);
        expect(u.editorTitle, dailyTitle);
      },
    );

    test(
      'returning to Today root from another tab keeps its note selected',
      () async {
        final u = await _wi258Open();
        await u.selection.showToday(shellDailyNote);

        await u.selection.selectTab(MobileTab.notes);
        expect(u.selected, isNull);
        await u.selection.selectTab(MobileTab.today);

        expect(u.selected, shellDailyNote);
        expect(u.editorTitle, isNotEmpty);
      },
    );
  });
}
