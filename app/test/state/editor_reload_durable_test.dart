// WI #264 (Spec #248 Req 45, D12, D10) part 2: AC 4's durable clause.
// `EditorController.reloadFromServer()` (the conflict view's Discard)
// removes the note's queued save from the durable unsent store too, and the
// write-ahead draft of the note's text with it, so a discarded text does not
// come back on the next launch as an unsent edit. Entries and drafts of
// other notes stay.
//
// The store is a real FileUnsentStore on a temp dir (awaited before it is
// deleted); the notes domain is the hosted double over a FakeVaultDb.
// Invented content only: "Garden plan" and "Seed list".
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import '../support/fake_vault_db.dart';
import '../support/hosted_notes_fakes.dart';
import '../support/mobile_unsent_rig.dart';

const _planId = '01J9PLAN0000000000000000264';
const _otherId = '01J9OTHER000000000000000264';

const _base = 'Beds\nTomatoes\nBeans\n';
const _mine = 'Beds\nTomatoes and basil\nBeans\n';
const _theirs = 'Beds\nTomatoes in pots\nBeans\n';

FakeVaultDb _gardenVault() => FakeVaultDb.v5()
  ..seedNote(
    id: _planId,
    title: 'Garden plan',
    content: _base,
    role: 'topic',
    version: 3,
  )
  ..seedNote(
    id: _otherId,
    title: 'Seed list',
    content: 'Peas\n',
    role: 'topic',
    version: 7,
  );

void _foreignWrite(UnsentEditorRig rig, String body, int version) {
  rig.db.db.execute(
    'UPDATE notes SET content_md = ?, version = ? WHERE id = ?',
    [body, version, _planId],
  );
}

Set<String> _ids(List<QueuedSave> saves) => {
  for (final q in saves) q.save.noteId,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reloadFromServer on the durable unsent store (AC 4, D10)', () {
    test('a Discard removes the held conflict entry from the store and keeps other notes entries', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final rig = await unsentEditorRig(db: _gardenVault(), store: store);
      // A queued save of another note, which must stay.
      rig.queue.put(
        vault: hostedPlanVault,
        noteId: _otherId,
        title: 'Seed list',
        text: 'Peas and beans\n',
        baseVersion: 7,
        now: rig.clock.now(),
        serverName: hostedServerName,
      );
      rig.queue.hold(
        hostedPlanVault,
        _otherId,
        SaveStatus.error,
        'update failed: server unreachable',
      );
      rig.ctrl.loadNote(rig.stored(_planId));
      rig.serverDown();
      await rig.typeAndSave(_mine);
      _foreignWrite(rig, _theirs, 4);
      await rig.serverAnswers();
      expect(rig.state.status, SaveStatus.conflict);
      expect(rig.entry(_planId)!.heldStatus, SaveStatus.conflict);
      await store.flush();
      final before = await store.load();
      expect(_ids(before.entries), {
        _planId,
        _otherId,
      }, reason: 'the held conflict is durable before the Discard');

      await rig.ctrl.reloadFromServer();
      await store.flush();

      final after = await store.load();
      expect(_ids(after.entries), {_otherId});
      expect(after.entries.single.save.text, 'Peas and beans\n');
      expect(_ids(after.drafts), isNot(contains(_planId)));
      expect(rig.state.contentMd, _theirs);
      expect(rig.state.status, SaveStatus.clean);
      expect(rig.entry(_planId), isNull);
    });

    test('a Discard on a conflict that was sent live leaves no entry and no draft of the note in the store', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final rig = await unsentEditorRig(db: _gardenVault(), store: store);
      rig.ctrl.loadNote(rig.stored(_planId));
      _foreignWrite(rig, _theirs, 4);
      await rig.typeAndSave(_mine);
      expect(rig.state.status, SaveStatus.conflict);
      await store.flush();
      final before = await store.load();
      expect(_ids(before.drafts), {
        _planId,
      }, reason: 'the note text is a durable draft before the Discard');

      await rig.ctrl.reloadFromServer();
      await store.flush();

      final after = await store.load();
      expect(_ids(after.entries), isNot(contains(_planId)));
      expect(_ids(after.drafts), isNot(contains(_planId)));
      expect(rig.state.status, SaveStatus.clean);
    });
  });
}
