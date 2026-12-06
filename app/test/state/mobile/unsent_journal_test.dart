// WI #254 (A5, D10, D15, Spec #248 Req 47, 16): the write-ahead journal.
// It saves the editor's read-only `EditorController.unconfirmedSave` as a
// draft in the queue's store on each debounced edit, before the network
// outcome, and (awaited) whenever the app goes inactive or paused. A
// confirmed save removes the draft once; a reload with no local edit writes
// nothing. Drafts stay outside `pendingSaveQueueProvider`'s state, so the
// "not saved" label never flashes while online. No queue file ever holds
// the access token. Time is a FakeClock; the lifecycle a FakeAppLifecycle.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/unsent_journal.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/today_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/fake_memex_cli.dart';
import '../../support/fake_vault_server.dart';
import '../../support/hosted_harness.dart';
import '../../support/hosted_notes_fakes.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_unsent_rig.dart';

/// The note the FakeVaultServer tests open in "home".
const _pantryId = '01KP0000000000000000000254';

Note _pantry() => Note(
  id: _pantryId,
  title: 'Pantry',
  contentMd: 'flour',
  frontmatter: '{}',
  version: 3,
  createdAt: DateTime(2026, 11, 1).millisecondsSinceEpoch,
  updatedAt: DateTime(2026, 11, 2).millisecondsSinceEpoch,
  tags: const [],
);

String _key(String noteId) =>
    '${hostedPlanVault.serverId}/${hostedPlanVault.vaultName}/$noteId';

List<String> _writeLog(RecordingUnsentStore s) => [
  for (final w in s.writes) '$w',
];

/// A mobile container whose saved server "nas" serves "home", with the
/// queue writing through to [store] and the journal alive; "home" is open.
Future<MobileRig> _mobileHome(
  RecordingUnsentStore store, {
  HostedServerFixture? server,
}) async {
  final rig = await mobileContainer(
    servers: [server ?? mobileServer()],
    overrides: [
      pendingSaveQueueProvider.overrideWith(
        (_) => PendingSaveQueue(store: store),
      ),
    ],
  );
  final outcome = await rig
      .read(vaultOpenControllerProvider)
      .openVault(mobileHomeRef);
  expect(outcome, isA<VaultOpened>());
  rig.container.listen(editorControllerProvider, (_, _) {});
  rig.container.listen(unsentJournalProvider, (_, _) {});
  await pumpEventQueue();
  return rig;
}

void main() {
  group('AC3 call counts', () {
    test('one debounced edit writes exactly one draft and the confirmed save removes it once', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));

      h.ctrl.onContentChanged('n');
      h.ctrl.onContentChanged('ne');
      h.ctrl.onContentChanged('new text');
      await h.fireDebounce();
      await h.queue.flush();

      expect(h.stored(wi254PlanId).contentMd, 'new text');
      expect(_writeLog(store), [
        'writeDraft ${_key(wi254PlanId)}',
        'removeDraft ${_key(wi254PlanId)}',
      ]);
      expect(store.draftsWritten.single.save.text, 'new text');
    });

    test('a serverChanged reload with no local edit writes nothing and the next edit writes one draft', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      h.db.db.execute(
        'UPDATE notes SET content_md = ?, version = ? WHERE id = ?',
        ['from the desk', 4, wi254PlanId],
      );

      expect(await h.ctrl.serverChanged(wi254PlanId), isTrue);
      await pumpEventQueue();
      expect(h.state.contentMd, 'from the desk');
      expect(store.writes, isEmpty);

      h.ctrl.onContentChanged('from the desk, then me');
      await h.fireDebounce();
      expect(store.callsOf('writeDraft'), hasLength(1));
      expect(store.draftsWritten.single.save.baseVersion, 4);
    });

    test('two debounced edits write two drafts and each confirmed save removes its draft once', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));

      await h.typeAndSave('first');
      await h.typeAndSave('second');
      await h.queue.flush();

      expect(h.stored(wi254PlanId).contentMd, 'second');
      expect(_writeLog(store), [
        'writeDraft ${_key(wi254PlanId)}',
        'removeDraft ${_key(wi254PlanId)}',
        'writeDraft ${_key(wi254PlanId)}',
        'removeDraft ${_key(wi254PlanId)}',
      ]);
      expect([for (final d in store.draftsWritten) d.save.baseVersion], [3, 4]);
    });
  });

  group('AC4 write ahead', () {
    test('the draft with text base version base text and title is in the store before the held save response arrives', () async {
      final store = RecordingUnsentStore();
      final server = mobileServer();
      final rig = await _mobileHome(store, server: server);
      server.serveSave(mobileVaultName, _pantryId, version: 4);
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(_pantry());
      server.server.hold();
      addTearDown(() async {
        // Teardowns run last in first out: let the released response land
        // before the container (registered earlier) is disposed.
        server.server.release();
        await pumpEventQueue();
      });

      editor.onContentChanged('flour\nsugar');
      rig.clock.advance(saveDebounce);
      await pumpEventQueue();

      final patch = [
        for (final r in server.server.requests)
          if (r.method == 'PATCH') r.url.path,
      ];
      expect(patch, ['/vaults/$mobileVaultName/api/v1/notes/$_pantryId']);
      expect(store.callsOf('writeDraft'), hasLength(1));
      final draft = store.draftsWritten.single;
      expect(draft.vault, mobileHomeRef);
      expect(draft.save.noteId, _pantryId);
      expect(draft.save.text, 'flour\nsugar');
      expect(draft.save.title, 'Pantry');
      expect(draft.save.baseVersion, 3);
      expect(draft.baseText, 'flour');
      expect(draft.baseTitle, 'Pantry');
      expect(draft.save.serverName, fakeServerName);
      expect(store.callsOf('removeDraft'), isEmpty);
      await store.flush();
    });

    test('unconfirmedSave reports the open hosted note edit with its base until the server confirms it', () async {
      final h = await unsentEditorRig(
        db: wi254PlainVault(),
        store: RecordingUnsentStore(),
      );
      h.ctrl.loadNote(h.stored(wi254PlanId));
      expect(h.ctrl.unconfirmedSave, isNull);

      h.ctrl.onContentChanged('new text');
      final typed = h.ctrl.unconfirmedSave;
      expect(typed, isNotNull);
      expect(typed!.vault, hostedPlanVault);
      expect(typed.noteId, wi254PlanId);
      expect(typed.title, 'Plan');
      expect(typed.text, 'new text');
      expect(typed.baseVersion, 3);
      expect(typed.baseText, 'old');
      expect(typed.baseTitle, 'Plan');

      final gate = Completer<void>();
      h.notes.writeGate = gate;
      await h.fireDebounce();
      expect(h.ctrl.unconfirmedSave?.text, 'new text');

      gate.complete();
      await pumpEventQueue();
      expect(h.stored(wi254PlanId).version, 4);
      expect(h.ctrl.unconfirmedSave, isNull);
    });

    test(
      'unconfirmedSave reports a virtual Today first edit with no base version',
      () async {
        final h = await unsentEditorRig(
          db: wi254PlainVault(),
          store: RecordingUnsentStore(),
        );
        h.c.read(tabsProvider.notifier).openToday(date: wi254Today);
        h.ctrl.loadNote(virtualTodayNote(wi254Today));
        expect(h.ctrl.unconfirmedSave, isNull);

        h.ctrl.onContentChanged('Morning pages');

        final u = h.ctrl.unconfirmedSave;
        expect(u, isNotNull);
        expect(u!.vault, hostedPlanVault);
        expect(u.noteId, const VirtualTodayTab(wi254Today).id);
        expect(u.title, wi254Today);
        expect(u.text, 'Morning pages');
        expect(u.baseVersion, isNull);
      },
    );

    test('a local vault edit is never journaled', () async {
      final dir = Directory.systemTemp.createTempSync('om254_local');
      addTearDown(() => wi254DeleteQuietly(dir));
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(
        db: wi254PlainVault(),
        store: store,
        vault: LocalVaultRef(dir.path),
      );
      h.ctrl.loadNote(h.stored(wi254PlanId));

      h.ctrl.onContentChanged('local text');
      expect(h.ctrl.unconfirmedSave, isNull);
      await h.fireDebounce();

      expect(store.callsOf('writeDraft'), isEmpty);
    });
  });

  group('AC3 AC4 edits typed while a save is in flight', () {
    test('a debounced edit typed while an earlier save is in flight writes its draft before the first response lands', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();

      await h.typeAndSave('first');
      await h.typeAndSave('second');

      expect(h.notes.writes, ['updateNote:$wi254PlanId@3'], reason: 'one save');
      expect(
        [for (final d in store.draftsWritten) d.save.text],
        ['first', 'second'],
      );
      expect(store.draftsWritten.last.save.baseVersion, 3);
      expect(store.draftsWritten.last.baseText, 'old');
      expect(store.callsOf('removeDraft'), isEmpty);

      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();
      expect(h.stored(wi254PlanId).contentMd, 'second');
      expect(store.callsOf('removeDraft'), hasLength(1));
      expect(store.writes.last.kind, 'removeDraft');
      expect((await store.inner.load()).drafts, isEmpty);
    });

    test('a title edit typed while an earlier save is in flight writes its draft with the new title', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('first');
      final before = store.draftsWritten.length;

      h.ctrl.onTitleChanged('Plan B');
      await h.fireDebounce();

      expect(store.draftsWritten, hasLength(before + 1));
      expect(store.draftsWritten.last.save.title, 'Plan B');
      expect(store.draftsWritten.last.save.text, 'first');
      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();
    });

    test('an edit that is not followed by a debounce writes no draft and a further edit restarts the debounce', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('first');

      h.ctrl.onContentChanged('second');
      h.clock.advance(saveDebounce - const Duration(milliseconds: 100));
      await pumpEventQueue();
      expect(store.draftsWritten, hasLength(1), reason: 'only the first');
      h.ctrl.onContentChanged('second again');
      h.clock.advance(saveDebounce - const Duration(milliseconds: 100));
      await pumpEventQueue();
      expect(store.draftsWritten, hasLength(1), reason: 'debounce restarted');
      h.clock.advance(const Duration(milliseconds: 100));
      await pumpEventQueue();

      expect(store.draftsWritten, hasLength(2));
      expect(store.draftsWritten.last.save.text, 'second again');
      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();
    });

    test('an edit followed by the container being disposed writes no draft when its debounce time passes', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      h.ctrl.onContentChanged('typed then closed');
      expect(store.draftsWritten, isEmpty, reason: 'before the debounce');

      h.c.dispose();
      h.clock.advance(saveDebounce * 2);
      await pumpEventQueue();

      expect(store.draftsWritten, isEmpty);
    });

    test('leaving a note while its save is in flight keeps its draft until the save lands and then removes it once', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('typed');
      expect(store.callsOf('writeDraft'), hasLength(1));

      h.ctrl.loadNote(h.stored(wi254OtherId));
      await pumpEventQueue();
      expect(store.callsOf('removeDraft'), isEmpty);
      expect((await store.inner.load()).drafts, hasLength(1));

      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();
      expect(h.stored(wi254PlanId).contentMd, 'typed');
      expect(store.callsOf('removeDraft'), hasLength(1));
      expect((await store.inner.load()).drafts, isEmpty);
    });

    test('leaving a note whose save then fails into the queue removes the draft and keeps the queued entry', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();
      h.serverDown();
      await h.typeAndSave('typed');
      h.ctrl.loadNote(h.stored(wi254OtherId));
      await pumpEventQueue();
      expect(store.callsOf('removeDraft'), isEmpty);

      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();

      expect(h.entry(wi254PlanId)?.save.text, 'typed');
      expect(store.callsOf('removeDraft'), hasLength(1));
      final held = await store.inner.load();
      expect(held.drafts, isEmpty);
      expect([for (final e in held.entries) e.save.text], ['typed']);
    });
  });

  group('AC3 AC7 a note opened again while its save is in flight', () {
    test('opening a note again while its save is in flight keeps its draft until the save lands and then removes it once', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final gate = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('typed');
      expect(store.callsOf('writeDraft'), hasLength(1));

      h.ctrl.loadNote(h.stored(wi254OtherId));
      h.ctrl.loadNote(h.stored(wi254PlanId));
      await pumpEventQueue();
      expect(store.callsOf('removeDraft'), isEmpty, reason: 'save in flight');
      expect((await store.inner.load()).drafts, hasLength(1));

      gate.complete();
      await pumpEventQueue();
      await h.queue.flush();
      expect(h.stored(wi254PlanId).contentMd, 'typed');
      expect(store.callsOf('removeDraft'), hasLength(1));
      expect((await store.inner.load()).drafts, isEmpty);
    });
  });

  group('AC3 AC7 a left note whose retry settles last', () {
    test('a left note draft goes once the retry that followed its in flight save lands', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final first = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('first');
      expect(h.notes.writes, hasLength(1), reason: 'the first save is out');

      // The note is opened again and its next text goes while the first
      // save is still out; the person leaves, then the server can't be
      // reached, so the second save queues (the draft stays: the first
      // save is still in hand).
      h.ctrl.loadNote(h.stored(wi254OtherId));
      h.ctrl.loadNote(h.stored(wi254PlanId));
      final second = h.notes.writeGate = Completer<void>();
      await h.typeAndSave('second');
      expect(h.notes.writes, hasLength(2), reason: 'both saves are out');
      h.ctrl.loadNote(h.stored(wi254OtherId));
      h.serverDown();
      second.complete();
      await pumpEventQueue();
      expect(h.entry(wi254PlanId)?.save.text, 'second');
      expect(
        (await store.inner.load()).drafts,
        hasLength(1),
        reason: 'in hand',
      );

      // The server answers: the entry's retry waits for the older save and
      // runs when that save lands.
      await h.serverAnswers();
      expect(
        (await store.inner.load()).drafts,
        hasLength(1),
        reason: 'in hand',
      );

      first.complete();
      await pumpEventQueue();
      await h.queue.flush();

      expect(h.stored(wi254PlanId).contentMd, 'second');
      expect(h.entries, isEmpty);
      expect(store.writes.last.kind, 'removeDraft');
      expect((await store.inner.load()).drafts, isEmpty);
    });
  });

  group('AC5 drafts stay outside the queue state', () {
    test('while online a save in flight keeps the not saved label null and zero edits though its draft is stored', () async {
      final store = RecordingUnsentStore();
      final server = mobileServer();
      final rig = await _mobileHome(store, server: server);
      server.serveSave(mobileVaultName, _pantryId, version: 4);
      final labels = <String?>[];
      final edits = <int>[];
      rig.container.listen(
        pendingSaveLabelProvider(_pantryId),
        (_, next) => labels.add(next),
        fireImmediately: true,
      );
      rig.container.listen(
        unsentCountsProvider(fakeServerId),
        (_, next) => edits.add(next.edits),
        fireImmediately: true,
      );
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(_pantry());
      server.server.hold();
      addTearDown(() async {
        // Teardowns run last in first out: let the released response land
        // before the container (registered earlier) is disposed.
        server.server.release();
        await pumpEventQueue();
      });

      editor.onContentChanged('flour\nyeast');
      rig.clock.advance(saveDebounce);
      await pumpEventQueue();

      expect(store.draftsWritten, isNotEmpty, reason: 'the draft is stored');
      expect(rig.read(pendingSaveQueueProvider), isEmpty);
      expect(labels, everyElement(isNull));
      expect(edits, everyElement(0));
      expect(rig.read(pendingSaveLabelProvider(_pantryId)), isNull);
      await store.flush();
    });
  });

  group('AC6 lifecycle flush', () {
    for (final (name, lifecycle) in [
      (
        'going inactive awaits the journal flush so the draft write lands before the handler completes',
        AppLifecycleState.inactive,
      ),
      (
        'going to the background awaits the journal flush so the draft write lands before the handler completes',
        AppLifecycleState.paused,
      ),
    ]) {
      test(name, () async {
        final inner = InMemoryUnsentStore();
        final store = RecordingUnsentStore(inner);
        final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
        h.ctrl.loadNote(h.stored(wi254PlanId));
        h.ctrl.onContentChanged('typed before the switch');
        await pumpEventQueue();
        expect(store.callsOf('writeDraft'), isEmpty, reason: 'no debounce yet');
        final gate = store.gate = Completer<void>();

        var done = false;
        final handled = h.journal
            .onLifecycle(lifecycle)
            .then((_) => done = true);
        await pumpEventQueue();

        expect(store.callsOf('writeDraft'), hasLength(1));
        expect(store.draftsWritten.single.save.text, 'typed before the switch');
        expect(done, isFalse, reason: 'the store write has not landed yet');
        gate.complete();
        await handled;
        expect(done, isTrue);
        final drafts = (await inner.load()).drafts;
        expect(
          [for (final d in drafts) d.save.text],
          ['typed before the switch'],
        );
      });
    }

    test('the fake lifecycle going to the background writes the open note draft through the journal', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));
      h.ctrl.onContentChanged('typed then backgrounded');
      await pumpEventQueue();

      h.lifecycle.pause();
      await pumpEventQueue();

      expect(store.draftsWritten, isNotEmpty);
      expect(store.draftsWritten.last.save.text, 'typed then backgrounded');
      expect(h.notes.writes, isEmpty, reason: 'the debounce has not fired');
      final before = store.writes.length;
      h.lifecycle.resume();
      await pumpEventQueue();
      expect(store.writes.length, before, reason: 'resumed writes nothing');
    });

    test('pausing with nothing unconfirmed writes no draft and pausing after an edit writes one', () async {
      final store = RecordingUnsentStore();
      final h = await unsentEditorRig(db: wi254PlainVault(), store: store);
      h.ctrl.loadNote(h.stored(wi254PlanId));

      await h.journal.onLifecycle(AppLifecycleState.paused);
      expect(store.callsOf('writeDraft'), isEmpty);

      h.ctrl.onContentChanged('edited');
      await h.journal.onLifecycle(AppLifecycleState.inactive);
      expect([for (final d in store.draftsWritten) d.save.text], ['edited']);
      await h.journal.onLifecycle(AppLifecycleState.resumed);
      expect(store.callsOf('writeDraft'), hasLength(1));
    });
  });

  group('AC14 no access token on disk', () {
    test('no queue file contains the access token', () async {
      final planted = ['om254', 'planted', 'access', 'token', '7f3a'].join('-');
      final server = HostedServerFixture(
        id: fakeServerId,
        name: fakeServerName,
        url: mobileServerUrl,
        token: planted,
        vaultName: mobileVaultName,
      );
      // The mobile root's own queue and store (under the app support dir).
      final rig = await mobileContainer(servers: [server]);
      expect(
        await rig.read(vaultOpenControllerProvider).openVault(mobileHomeRef),
        isA<VaultOpened>(),
      );
      rig.container.listen(editorControllerProvider, (_, _) {});
      rig.container.listen(unsentJournalProvider, (_, _) {});
      server.serveSave(mobileVaultName, _pantryId, version: 4);
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(_pantry());
      server.server.hold();
      editor.onContentChanged('pantry list');
      rig.clock.advance(saveDebounce);
      await pumpEventQueue();
      server.server.failure = FakeServerFailure.refused;
      server.server.release();
      await pumpEventQueue();
      editor.onContentChanged('pantry list two');
      rig.clock.advance(saveDebounce);
      await pumpEventQueue();
      final queue = rig.read(pendingSaveQueueProvider.notifier);
      await queue.putPhoto(
        vault: mobileHomeRef,
        name: 'IMG-20261130-091500.jpg',
        sha256: List.filled(64, 'e').join(),
        bytes: Uint8List.fromList(planted.codeUnits.reversed.toList()),
      );
      await rig.read(unsentJournalProvider)?.flush();
      await queue.flush();

      expect(
        wi254FilesContaining(rig.appSupport, 'pantry list'),
        isNotEmpty,
        reason: 'the queue and its drafts are on disk',
      );
      expect(wi254FilesContaining(rig.appSupport, planted), isEmpty);
      expect(wi254FilesContaining(rig.appSupport, 'Bearer'), isEmpty);
    });
  });

  group('WI 366 mind map view state in drafts', () {
    Future<UnsentEditorRig> mapRig(RecordingUnsentStore store) async {
      final db = wi366Vault();
      final h = await unsentEditorRig(
        db: db,
        store: store,
        cli: FakeMemexCli()..onWi366UpdateWrites(db),
      );
      h.ctrl.loadNote(h.stored(wi366MapId));
      return h;
    }

    test('unconfirmedSave carries the mindMap and baseMindMap of the open map note', () async {
      final h = await mapRig(RecordingUnsentStore());
      final fold = wi366Fold('Getting there');

      h.ctrl.onViewStateChanged(fold);

      final u = h.ctrl.unconfirmedSave;
      expect(u, isNotNull);
      expect(u?.mindMap, fold);
      expect(u?.baseMindMap, {'layout': 'right'});
      expect(u?.text, wi366MapBody);
      expect(u?.baseVersion, 3);
    });

    test('a view state only edit writes a journal draft with mindMap and baseMindMap', () async {
      final store = RecordingUnsentStore();
      final h = await mapRig(store);
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await pumpEventQueue();
      });
      final fold = wi366Fold('What to pack');

      h.ctrl.onViewStateChanged(fold);
      await h.fireDebounce();

      expect(store.callsOf('writeDraft'), hasLength(1));
      final draft = store.draftsWritten.single;
      expect(draft.save.noteId, wi366MapId);
      expect(draft.save.text, wi366MapBody);
      expect(draft.save.baseVersion, 3);
      expect(draft.mindMap, fold);
      expect(draft.baseMindMap, {'layout': 'right'});

      gate.complete();
      await pumpEventQueue();
      expect(h.notes.updateMindMaps, [fold]);
      await h.queue.flush();
      expect(store.callsOf('removeDraft'), hasLength(1));
    });

    test('a changed mindMap alone writes a new draft and the same values again write none', () async {
      final store = RecordingUnsentStore();
      final h = await mapRig(store);
      const body = 'Getting there\nWhere to stay\nWhat to pack\nBudget\n';
      final fold = wi366Fold('Getting there');

      h.ctrl.onContentChanged(body);
      await h.journal.flush();
      expect(store.callsOf('writeDraft'), hasLength(1));
      expect(store.draftsWritten.last.mindMap, {'layout': 'right'});

      h.ctrl.onViewStateChanged(fold);
      await h.journal.flush();
      expect(store.callsOf('writeDraft'), hasLength(2));
      expect(store.draftsWritten.last.save.text, body);
      expect(store.draftsWritten.last.mindMap, fold);
      expect(store.draftsWritten.last.baseMindMap, {'layout': 'right'});

      await h.journal.flush();
      h.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      await h.journal.flush();
      expect(store.callsOf('writeDraft'), hasLength(2));
    });

    test('a view state changed away and back to a deep-equal copy before the next draft writes no new draft', () async {
      final store = RecordingUnsentStore();
      final h = await mapRig(store);
      final fold = wi366Fold('Getting there');

      h.ctrl.onViewStateChanged(fold);
      await h.journal.flush();
      expect(store.callsOf('writeDraft'), hasLength(1));
      expect(store.draftsWritten.single.mindMap, fold);

      // Away and back to a fresh map holding the same values: the journal
      // compares them deep, not by identity.
      h.ctrl.onViewStateChanged(wi366Fold('What to pack'));
      h.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      expect(identical(h.ctrl.unconfirmedSave?.mindMap, fold), isFalse);
      await h.journal.flush();

      expect(store.callsOf('writeDraft'), hasLength(1));

      // A different value still writes.
      h.ctrl.onViewStateChanged(wi366Fold('Where to stay'));
      await h.journal.flush();
      expect(store.callsOf('writeDraft'), hasLength(2));
      expect(store.draftsWritten.last.mindMap, wi366Fold('Where to stay'));
    });

    test('a fold typed while an earlier save is in flight writes its draft on the debounce before the first response lands', () async {
      final store = RecordingUnsentStore();
      final h = await mapRig(store);
      final gate = h.notes.writeGate = Completer<void>();
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await pumpEventQueue();
      });
      final first = wi366Fold('Getting there');
      final second = wi366Fold('What to pack');
      h.ctrl.onViewStateChanged(first);
      await h.fireDebounce();
      final before = store.draftsWritten.length;
      expect(store.draftsWritten.last.mindMap, first);

      h.ctrl.onViewStateChanged(second);
      h.clock.advance(saveDebounce - const Duration(milliseconds: 100));
      await pumpEventQueue();
      expect(store.draftsWritten, hasLength(before), reason: 'not yet');
      h.clock.advance(const Duration(milliseconds: 100));
      await pumpEventQueue();

      expect(h.notes.writes, ['updateNote:$wi366MapId@3'], reason: 'one save');
      expect(store.draftsWritten, hasLength(before + 1));
      expect(store.draftsWritten.last.mindMap, second);
      expect(store.draftsWritten.last.baseMindMap, {'layout': 'right'});
      expect(store.callsOf('removeDraft'), isEmpty);
    });
  });
}
