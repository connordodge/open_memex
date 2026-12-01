// WI #264 (Spec #248 Req 45, D12) part 1: `EditorController.reloadFromServer()`
// (the conflict view's "Reload from <server>" after Discard). It reads the
// open note from the server and shows the server's text and title on the
// server's version, clean, with the conflict cleared; it removes the note's
// queued save (other notes' queued saves stay; the durable store follows
// from A5's write-through and is pinned in part 2); and it cancels a save
// debounce waiting, so no stale text is sent afterwards. The server body
// becomes the merge base of the next conflict.
//
// The notes domain is the hosted double (`HostedNotesAccess`) over a
// FakeVaultDb / FakeMemexCli that writes like `memex update`. Time is a
// FakeClock.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/hosted_notes_fakes.dart';
import '../support/today_cli_fakes.dart';

const _planId = '01J9PLAN0000000000000000264';
const _otherId = '01J9OTHER000000000000000264';

const _base = 'Beds\nTomatoes\nBeans\n';
const _mine = 'Beds\nTomatoes and basil\nBeans\n';
const _theirs = 'Beds\nTomatoes in pots\nBeans\n';

class _H {
  _H(this.c, this.doubles, this.db, this.clock);
  final ProviderContainer c;
  final HostedVaultDoubles doubles;
  final FakeVaultDb db;
  final FakeClock clock;

  EditorController get ctrl => c.read(editorControllerProvider.notifier);
  EditorStateValue get state => c.read(editorControllerProvider);
  HostedNotesAccess get notes =>
      doubles.notesFor(c.read(currentVaultProvider)!);

  Note stored(String id) => db.getNote(id)!;

  QueuedSave? queued(String noteId) {
    for (final q in c.read(pendingSaveQueueProvider)) {
      if (q.save.noteId == noteId) return q;
    }
    return null;
  }

  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await pumpEventQueue();
  }

  Future<void> typeAndSave(String text) async {
    ctrl.onContentChanged(text);
    await fireDebounce();
  }

  void serverDown() => notes.writeError = nasUnreachable();

  Future<void> serverAnswers() async {
    notes
      ..writeError = null
      ..commitBeforeError = false;
    setHostedStatus(c, HostedConnectionStatus.connected);
    await pumpEventQueue();
  }
}

Future<Directory> _localVaultDir() async {
  final dir = await Directory.systemTemp.createTemp('om264_local');
  addTearDown(() async {
    await UiStateStore(vaultPath: dir.path).flush();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

Future<_H> _editor(FakeVaultDb db, {required VaultRef vault}) async {
  final dir = await Directory.systemTemp.createTemp('om264_reload');
  final cli = FakeMemexCli()..onUpdateWrites(db);
  final clock = FakeClock(DateTime(2026, 11, 30, 9));
  final doubles = HostedVaultDoubles(db: db, cli: cli, vaultPath: dir.path);
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(cli),
      clockProvider.overrideWithValue(clock),
      hostedAccessOverride(doubles),
    ],
  );
  recordHostedOutcomes(doubles, c);
  addTearDown(() {
    c.dispose();
    db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  c.read(vaultAccessProvider);
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  if (vault is HostedVaultRef) {
    setHostedStatus(c, HostedConnectionStatus.connected);
  }
  await pumpEventQueue();
  return _H(c, doubles, db, clock);
}

Future<_H> _hosted(FakeVaultDb db) => _editor(db, vault: hostedPlanVault);

Future<_H> _local(FakeVaultDb db) async =>
    _editor(db, vault: LocalVaultRef((await _localVaultDir()).path));

/// "Garden plan" (a topic note holding [_base] at version 3) and "Seed list"
/// (`Peas` at version 7).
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

/// Another writer changes [id] on the server to [body] (and [title]) at
/// [version].
void _foreignWrite(
  FakeVaultDb db,
  String id,
  String body,
  int version, {
  String? title,
}) {
  db.db.execute('UPDATE notes SET content_md = ?, version = ? WHERE id = ?', [
    body,
    version,
    id,
  ]);
  if (title != null) {
    db.db.execute('UPDATE notes SET title = ? WHERE id = ?', [title, id]);
  }
}

/// "Garden plan" open in a non-daily conflict: the person typed [_mine]
/// while the server moved to [_theirs] at version 4.
Future<void> _plainConflict(_H h) async {
  h.ctrl.loadNote(h.stored(_planId));
  _foreignWrite(h.db, _planId, _theirs, 4);
  await h.typeAndSave(_mine);
  expect(h.state.status, SaveStatus.conflict);
}

/// "Garden plan" open with a held conflict in the queue: its save could not
/// reach the server, the server moved to [_theirs] at version 4, and the
/// retry met a line changed on both sides.
Future<void> _queuedConflict(_H h) async {
  h.ctrl.loadNote(h.stored(_planId));
  h.serverDown();
  await h.typeAndSave(_mine);
  expect(h.queued(_planId), isNotNull);
  _foreignWrite(h.db, _planId, _theirs, 4);
  await h.serverAnswers();
  expect(h.state.status, SaveStatus.conflict);
  expect(h.queued(_planId)!.heldStatus, SaveStatus.conflict);
}

void _expectServerCopy(_H h, {String title = 'Garden plan'}) {
  expect(h.state.contentMd, _theirs);
  expect(h.state.title, title);
  expect(h.state.lastSavedVersion, 4);
  expect(h.state.status, SaveStatus.clean);
  expect(h.state.errorMessage, isNull);
  expect(h.state.conflictServerText, isNull);
  expect(h.state.conflictServerVersion, isNull);
  expect(h.state.conflictHunks, isEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reloadFromServer replaces the local text (AC 4)', () {
    test('reloadFromServer after a non daily conflict shows the server text title and version clean with the conflict cleared', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.ctrl.onTitleChanged('Garden plans');
      _foreignWrite(h.db, _planId, _theirs, 4, title: 'Garden plan 2027');
      await h.typeAndSave(_mine);
      expect(h.state.status, SaveStatus.conflict);
      final writes = h.notes.writes.length;

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h, title: 'Garden plan 2027');
      // Reloading writes nothing, and nothing is sent afterwards.
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, _theirs);
      expect(h.stored(_planId).version, 4);
    });

    test('reloadFromServer on a local vault replaces the conflicted text with the stored note', () async {
      final h = await _local(_gardenVault());
      await _plainConflict(h);

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(
        h.notes.reads.where((r) => r == 'getNote:$_planId').length,
        greaterThanOrEqualTo(2),
      );
    });

    test('reloadFromServer removes the queued save of the note and keeps the queued saves of other notes', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      h.c
          .read(pendingSaveQueueProvider.notifier)
          .put(
            vault: hostedPlanVault,
            noteId: _otherId,
            title: 'Seed list',
            text: 'Peas\nCarrots\n',
            baseVersion: 7,
            now: h.clock.now(),
            serverName: hostedServerName,
          );

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
      expect(h.c.read(notePendingSaveProvider(_planId)), isFalse);
      final other = h.queued(_otherId);
      expect(other, isNotNull);
      expect(other!.save.text, 'Peas\nCarrots\n');
      expect(other.save.baseVersion, 7);
      // Opening the note again shows the server copy, not the queued text.
      h.ctrl.loadNote(h.stored(_otherId));
      h.ctrl.loadNote(h.stored(_planId));
      expect(h.state.contentMd, _theirs);
      expect(h.state.status, SaveStatus.clean);
    });

    test('reloadFromServer cancels a pending save debounce so no stale save is sent', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      final writes = h.notes.writes.length;
      // The person keeps typing: a save debounce is armed.
      h.ctrl.onContentChanged('${_mine}Peas\n');

      await h.ctrl.reloadFromServer();
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      _expectServerCopy(h);
      expect(h.stored(_planId).contentMd, _theirs);
    });

    test('after reloadFromServer the server body is the merge base of the next conflict', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      await h.ctrl.reloadFromServer();
      final writes = h.notes.writes.length;
      // Another writer changes the last line; the person the first.
      _foreignWrite(h.db, _planId, 'Beds\nTomatoes in pots\nBeans later\n', 5);

      await h.typeAndSave('Beds and basil\nTomatoes in pots\nBeans\n');

      expect(h.notes.writes.sublist(writes), [
        'updateNote:$_planId@4',
        'updateNote:$_planId@5',
      ]);
      expect(
        h.stored(_planId).contentMd,
        'Beds and basil\nTomatoes in pots\nBeans later\n',
      );
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 6);
    });

    test('a reload whose server read fails keeps the local text and the queued save and a later reload replaces them', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      h.notes.readError = nasUnreachable();

      try {
        await h.ctrl.reloadFromServer();
      } on Object catch (_) {
        // How the failure surfaces is the caller's concern; nothing is
        // discarded.
      }

      expect(h.state.contentMd, _mine);
      expect(h.state.status, SaveStatus.conflict);
      expect(h.queued(_planId), isNotNull);
      expect(h.queued(_planId)!.save.text, _mine);

      h.notes.readError = null;
      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
    });

    test('a reload that lands after the editor switched notes leaves the other note untouched', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);

      final reload = h.ctrl.reloadFromServer();
      h.ctrl.loadNote(h.stored(_otherId));
      await reload;

      expect(h.ctrl.activeNoteId, _otherId);
      expect(h.state.contentMd, 'Peas\n');
      expect(h.state.title, 'Seed list');
      expect(h.state.lastSavedVersion, 7);
      expect(h.state.status, SaveStatus.clean);

      // Back on the note, a reload there replaces its text.
      h.ctrl.loadNote(h.stored(_planId));
      await h.ctrl.reloadFromServer();
      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
    });
  });
}
